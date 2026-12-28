// Keep the native window out of composition until AHK initialization and WPF rendering finish.
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Threading;

internal sealed class RmtFirstFrame
{
    static readonly HashSet<Window> Pending = new HashSet<Window>();
    // 同一 UI 线程连续建窗时，慢一帧的旧窗口不能盖住后打开的对话框。
    [ThreadStatic] static IntPtr latestInteractive;
    readonly Window window;
    readonly IntPtr hwnd;
    readonly bool startHidden;
    readonly DispatcherPriority revealPriority;
    readonly Action beforeReveal;
    readonly Action afterReveal;
    FrameworkElement shell, content;
    Action loadContent;
    bool positionReady;
    bool initialized, rendered, queued, finished, cloaked, layered, opacityFallback;
    DispatcherTimer revealTimeout, loadedRetry;
    int originalExStyle;
    double originalOpacity;

    public static bool IsPending(Window window) { return Pending.Contains(window); }

    public RmtFirstFrame(Window window, bool waitForInitialization, bool startHidden, Action beforeReveal = null, Action afterReveal = null)
    {
        this.window = window;
        this.startHidden = startHidden;
        // 主窗和宏编辑器完成初始化和渲染后，先于后台列表重排显示。弹窗仍等待定位等后台任务。
        revealPriority = true.Equals(window.Resources["RmtMainFirstFrame"]) || true.Equals(window.Resources["RmtMacroEditor"])
            ? DispatcherPriority.Loaded : DispatcherPriority.ContextIdle;
        this.beforeReveal = beforeReveal;
        this.afterReveal = afterReveal;
        positionReady = !(window.Resources["RmtPanelPositionPending"] is bool
            && (bool)window.Resources["RmtPanelPositionPending"]);
        initialized = !waitForInitialization;
        // EnsureHandle creates HWND without showing it. Taskbar styles must also be set now.
        hwnd = new WindowInteropHelper(window).EnsureHandle();
        if (!startHidden && window.ShowActivated)
            latestInteractive = hwnd;
        RmtCaptureExclusion.Apply(window, hwnd);
        Pending.Add(window);
        window.ContentRendered += OnContentRendered;
        window.Closed += OnClosed;
        var source = HwndSource.FromHwnd(hwnd);
        var background = window.Background as SolidColorBrush;
        if (!window.AllowsTransparency && source != null && source.CompositionTarget != null && background != null)
            source.CompositionTarget.BackgroundColor = background.Color;
        try
        {
            int cloak = 1; // DWMWA_CLOAK: continue rendering, but do not present the unfinished HWND.
            cloaked = AhkWpfEngine.DwmSetWindowAttribute(hwnd, 13, ref cloak, 4) == 0;
        }
        catch { }

        // 不抢焦点的窗口（界面宏的悬浮球）：XAML 根上写 Tag="BallNoActivate"。
        // 样式必须在这里打 —— EnsureHandle 已建出 HWND、Show 还没发生，正好赶上系统注册窗口样式；
        // ShowActivated=False 只保证「首次 Show 不上前台」，之后任何一次点击命中都会让系统把窗口
        // 激活（用户正在输入的窗口当场失焦）。交给 AHK 在句柄回传后补 SetWindowLong 有个
        // 几十到几百毫秒的空档，而收球后用户第一件事往往就是去点它。
        try
        {
            string tag = window.Tag as string;
            if (tag != null && tag.IndexOf("BallNoActivate", StringComparison.Ordinal) >= 0)
            {
                int ex = AhkWpfEngine.GetWindowLong(hwnd, -20);
                ex |= 0x80;         // WS_EX_TOOLWINDOW：不进任务栏 / Alt+Tab
                ex |= 0x08000000;   // WS_EX_NOACTIVATE：点击、拖动都不激活
                AhkWpfEngine.SetWindowLong(hwnd, -20, new IntPtr(ex));
            }
        }
        catch { }
        if (!cloaked)
        {
            // Windows 7 has no DWMWA_CLOAK. Keep opaque HWNDs transparent at the native layer.
            if (!window.AllowsTransparency)
            {
                originalExStyle = AhkWpfEngine.GetWindowLong(hwnd, -20);
                AhkWpfEngine.SetWindowLong(hwnd, -20, new IntPtr(originalExStyle | 0x80000));
                layered = AhkWpfEngine.SetLayeredWindowAttributes(hwnd, 0, 0, 2);
                if (!layered)
                    AhkWpfEngine.SetWindowLong(hwnd, -20, new IntPtr(originalExStyle));
            }
            if (!layered)
            {
                originalOpacity = window.Opacity;
                window.Opacity = 0;
                opacityFallback = true;
            }
        }
    }

    // 仅显式提供占位层且尺寸独立于正文的窗口可提前显示。
    public void PrepareShell()
    {
        if (!cloaked || startHidden || !positionReady || window.SizeToContent != SizeToContent.Manual
            || window.AllowsTransparency || double.IsNaN(window.Width) || double.IsNaN(window.Height)) return;
        var placeholder = window.FindName("RmtOpeningShell") as FrameworkElement;
        var body = window.FindName("RmtDeferredContent") as FrameworkElement;
        if (placeholder == null || body == null || placeholder.Parent != body.Parent) return;
        shell = placeholder;
        content = body;
        System.Windows.Controls.Panel.SetZIndex(shell, 1);
        content.Visibility = Visibility.Collapsed;
        shell.Visibility = Visibility.Visible;
    }

    public bool HasShell { get { return shell != null; } }

    public void LoadAfterShell(Action load)
    {
        if (shell == null || rendered) { load(); return; }
        loadContent = load;
        if (beforeReveal != null) beforeReveal();
    }

    // 发送成功不代表宿主已收到通知。仅重发可按窗口 ID 和句柄去重的建窗通知。
    public void NotifyLoaded(Action notify)
    {
        if (finished) return;
        notify();
        if (initialized || loadedRetry != null) return;
        int remaining = 2;
        loadedRetry = new DispatcherTimer(TimeSpan.FromSeconds(1), DispatcherPriority.Normal,
            (sender, args) =>
            {
                if (finished || initialized || --remaining == 0)
                    StopLoadedRetry();
                if (!finished && !initialized) notify();
            }, window.Dispatcher);
    }

    void StopLoadedRetry()
    {
        if (loadedRetry == null) return;
        loadedRetry.Stop();
        loadedRetry = null;
    }

    public void CompleteInitialization()
    {
        if (finished) return;
        initialized = true;
        StopLoadedRetry();
        // 桌面登录期间可能没有 ContentRendered 或下一次 Rendering。
        // 仅在指定窗口初值已回填后计时，正常揭盖和关闭都会撤销定时器。
        if (revealTimeout == null && (true.Equals(window.Resources["RmtMainFirstFrame"])
            || true.Equals(window.Resources["RmtRevealTimeout"])))
        {
            revealTimeout = new DispatcherTimer(TimeSpan.FromSeconds(1),
                DispatcherPriority.Loaded, EnsureWindowRevealed, window.Dispatcher);
        }
        QueueReveal();
    }

    public void CompletePanelPosition()
    {
        positionReady = true;
        QueueReveal();
    }

    void OnContentRendered(object sender, EventArgs args)
    {
        rendered = true;
        if (loadContent != null)
        {
            // 首次合成只包含标题栏和占位层。通知 AHK 准备初值，与正文布局并行。
            var load = loadContent;
            loadContent = null;
            int cloak = 0;
            if (AhkWpfEngine.DwmSetWindowAttribute(hwnd, 13, ref cloak, 4) == 0)
            {
                cloaked = false;
                ActivateOnReveal();
            }
            content.Visibility = Visibility.Visible;
            load();
        }
        QueueReveal();
    }

    void QueueReveal()
    {
        if (finished || queued || !initialized || !rendered || !positionReady) return;
        queued = true;
        if (shell != null)
        {
            // 初值已全部应用，下一次布局直接绘制正文，无需再等一轮 Loaded。
            shell.Visibility = Visibility.Collapsed;
            CompositionTarget.Rendering += OnRendering;
            window.InvalidateVisual();
            return;
        }
        // Place and resize the concealed HWND before waiting for its final render.
        window.Dispatcher.BeginInvoke(new Action(PrepareReveal), revealPriority);
    }

    void EnsureWindowRevealed(object sender, EventArgs args)
    {
        revealTimeout.Stop();
        if (finished || !positionReady || loadContent != null) return;
        if (!queued) PrepareReveal();
        Reveal();
    }

    void PrepareReveal()
    {
        if (finished) return;
        if (beforeReveal != null) beforeReveal();
        window.UpdateLayout();
        if (opacityFallback) window.Opacity = originalOpacity;
        CompositionTarget.Rendering += OnRendering;
        window.InvalidateVisual();
    }

    void OnRendering(object sender, EventArgs args)
    {
        CompositionTarget.Rendering -= OnRendering;
        window.Dispatcher.BeginInvoke(new Action(Reveal), revealPriority);
    }

    void Reveal()
    {
        if (finished) return;
        // For -min, hide the HWND before lifting the cover; WPF Visibility stays Visible.
        if (startHidden) AhkWpfEngine.ShowWindow(hwnd, 0);
        if (cloaked)
        {
            int cloak = 0;
            AhkWpfEngine.DwmSetWindowAttribute(hwnd, 13, ref cloak, 4);
        }
        if (layered)
        {
            AhkWpfEngine.SetLayeredWindowAttributes(hwnd, 0, 255, 2);
            // Preserve taskbar/owner styles installed after EnsureHandle.
            if ((originalExStyle & 0x80000) == 0)
            {
                int ex = AhkWpfEngine.GetWindowLong(hwnd, -20);
                AhkWpfEngine.SetWindowLong(hwnd, -20, new IntPtr(ex & ~0x80000));
            }
        }
        Finish();
        if (shell == null || cloaked) ActivateOnReveal();
        RmtWindowFrame.Sync(window);
        if (afterReveal != null) afterReveal();
    }

    void ActivateOnReveal()
    {
        // Show 时窗口仍被 DWM 隐藏。首帧真正可见后再请求一次前置，不修改普通窗口的置顶属性。
        if (!startHidden && latestInteractive == hwnd && window.ShowActivated && window.IsVisible
            && window.IsEnabled && window.WindowState != WindowState.Minimized
            && AhkWpfEngine.IsWindowVisible(hwnd) && (AhkWpfEngine.GetWindowLong(hwnd, -20) & 0x08000000) == 0
            && AhkWpfEngine.GetForegroundWindow() != hwnd)
        {
            // HWND_TOP / SWP_NOSIZE | SWP_NOMOVE | SWP_NOACTIVATE | SWP_NOOWNERZORDER
            AhkWpfEngine.SetWindowPos(hwnd, IntPtr.Zero, 0, 0, 0, 0, 0x213);
            AhkWpfEngine.SetForegroundWindow(hwnd);
        }
    }

    void OnClosed(object sender, EventArgs args) { Finish(); }

    void Finish()
    {
        finished = true;
        StopLoadedRetry();
        if (revealTimeout != null) revealTimeout.Stop();
        loadContent = null;
        Pending.Remove(window);
        CompositionTarget.Rendering -= OnRendering;
        window.ContentRendered -= OnContentRendered;
        window.Closed -= OnClosed;
    }
}

// Display affinity must be set by the process that owns the HWND, before its first reveal.
internal static class RmtCaptureExclusion
{
    [DllImport("user32.dll", SetLastError = true)]
    static extern bool SetWindowDisplayAffinity(IntPtr hwnd, uint affinity);

    internal static void Apply(Window owner, IntPtr hwnd)
    {
        string tag = owner.Tag as string;
        if (tag == null || tag.IndexOf("RmtExcludeFromCapture", StringComparison.Ordinal) < 0)
            return;
        // Windows 10 2004+: omit the window rather than covering the captured desktop in black.
        SetWindowDisplayAffinity(hwnd, 0x11); // WDA_EXCLUDEFROMCAPTURE
    }
}
