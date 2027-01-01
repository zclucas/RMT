// 窗口直接显示。首帧状态只用于协调布局、初始化和就绪通知。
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
    readonly bool startHidden, mainWindow, useRevealTimeout;
    readonly DispatcherPriority revealPriority;
    readonly Action beforeReveal;
    readonly Action afterReveal;
    bool positionReady;
    bool initialized, rendered, queued, finished;
    DispatcherTimer revealTimeout;
    public static bool IsPending(Window window) { return Pending.Contains(window); }

    public RmtFirstFrame(Window window, bool waitForInitialization, bool startHidden, Action beforeReveal = null, Action afterReveal = null)
    {
        this.window = window;
        this.startHidden = startHidden;
        // 主窗和宏编辑器完成初始化和渲染后，先于后台列表重排通知宿主。弹窗仍等待定位等后台任务。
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
        mainWindow = true.Equals(window.Resources["RmtMainFirstFrame"]);
        useRevealTimeout = mainWindow || true.Equals(window.Resources["RmtRevealTimeout"]);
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
    }

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    static extern bool SetProp(IntPtr hwnd, string name, IntPtr value);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    static extern IntPtr RemoveProp(IntPtr hwnd, string name);

    // 仅在 Loaded 后允许宿主补领句柄，避免同名旧窗口或尚未加载的窗口被接管。
    public void MarkMainLoaded(string id)
    {
        if (!mainWindow) return;
        string key = "RMT.Loaded." + id;
        if (SetProp(hwnd, key, new IntPtr(1)))
            window.Closed += delegate { RemoveProp(hwnd, key); };
    }

    public void CompleteInitialization()
    {
        if (finished) return;
        initialized = true;
        // 桌面登录期间可能没有 ContentRendered 或下一次 Rendering。
        // 仅在指定窗口初值已回填后计时，首帧就绪和关闭都会撤销定时器。
        if (revealTimeout == null && useRevealTimeout)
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
        QueueReveal();
    }

    void QueueReveal()
    {
        if (finished || queued || !initialized || !rendered || !positionReady) return;
        queued = true;
        window.Dispatcher.BeginInvoke(new Action(PrepareReveal), revealPriority);
    }

    void EnsureWindowRevealed(object sender, EventArgs args)
    {
        revealTimeout.Stop();
        if (finished || !positionReady) return;
        if (!queued) PrepareReveal();
        Reveal();
    }

    void PrepareReveal()
    {
        if (finished) return;
        if (beforeReveal != null) beforeReveal();
        window.UpdateLayout();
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
        // 后台启动由 ShowEngineWindow 处理，迟到的通知不能再次隐藏窗口。
        Finish();
        ActivateOnReveal();
        RmtWindowFrame.Sync(window);
        if (afterReveal != null) afterReveal();
    }

    void ActivateOnReveal()
    {
        // 只为最新打开的可交互窗口补一次激活。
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
        if (revealTimeout != null) revealTimeout.Stop();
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
