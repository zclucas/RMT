using System;
using System.Collections.Generic;
using System.Globalization;
using System.Runtime.InteropServices;
using System.Text.RegularExpressions;
using System.Threading;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Threading;

// =============================================================================
// 状态栏：采样、读数、资源明细、悬停与钉住，全在引擎进程内完成
// =============================================================================
// 不放 AHK 的原因：AHK 没有线程，WMI/PDH 这类阻塞查询只能再起一个进程、再配一套
// 共享内存与序号协议；引擎本身是常驻 .NET 进程，采样丢线程池即可。
// AHK 只推两样（都不涉及持久化）：启动、下载/通知计数与运行中的宏标签。
//
// 采样口径与旧的 AHK 版一致，改之前先对一遍：
//   CPU  —— GetSystemTimes 的 delta 作分母；RMT 取内部进程 kernel+user 之和的占比，
//           单个进程也是占整机的百分比（100% 表示所有核心跑满）。
//   GPU  —— PDH 的 \GPU Engine(*)\Utilization Percentage。单个进程取它最忙的那个引擎；
//           整机 / RMT 的总量按引擎求和后取最大值（不把 3D、Copy、Decode 叠一起）。
//   内存 —— GlobalMemoryStatusEx 取整机，psapi 逐进程取工作集。
public partial class AhkWpfEngine
{
    // Clone the glyph before AHK removes the row. The overlay survives list refreshes.
    private void AnimateStatusExtensionFlight(string sourceName)
    {
        var source = FindControlByPath(sourceName) as TextBlock;
        var target = FindControlByPath("StatusTabDownloadsGlyph") as FrameworkElement;
        var layer = FindControlByPath("StatusDownloadFlightLayer") as Canvas;
        if (source == null || target == null || layer == null || !source.IsVisible || !target.IsVisible)
            return;
        Point start = source.TranslatePoint(new Point(source.ActualWidth / 2, source.ActualHeight / 2), layer);
        Point end = target.TranslatePoint(new Point(target.ActualWidth / 2, target.ActualHeight / 2), layer);
        var glyph = new TextBlock {
            Text = source.Text, FontFamily = source.FontFamily, FontSize = 30,
            Foreground = source.Foreground, Width = 40, Height = 40,
            TextAlignment = TextAlignment.Center, IsHitTestVisible = false,
            RenderTransformOrigin = new Point(0.5, 0.5)
        };
        Canvas.SetLeft(glyph, -20);
        Canvas.SetTop(glyph, -20);
        var transform = new TransformGroup();
        var scale = new ScaleTransform(1, 1);
        var move = new TranslateTransform();
        transform.Children.Add(scale);
        transform.Children.Add(move);
        glyph.RenderTransform = transform;
        var figure = new PathFigure { StartPoint = start };
        figure.Segments.Add(new QuadraticBezierSegment(
            new Point(start.X + (end.X - start.X) * 0.2, Math.Min(start.Y, end.Y) - 70), end, true));
        var path = new PathGeometry();
        path.Figures.Add(figure);
        path.Freeze();
        var duration = new Duration(TimeSpan.FromMilliseconds(480));
        var x = new System.Windows.Media.Animation.DoubleAnimationUsingPath {
            PathGeometry = path, Source = System.Windows.Media.Animation.PathAnimationSource.X,
            Duration = duration, AccelerationRatio = 0.15, DecelerationRatio = 0.3
        };
        var y = new System.Windows.Media.Animation.DoubleAnimationUsingPath {
            PathGeometry = path, Source = System.Windows.Media.Animation.PathAnimationSource.Y,
            Duration = duration, AccelerationRatio = 0.15, DecelerationRatio = 0.3
        };
        x.Completed += delegate { layer.Children.Remove(glyph); };
        layer.Children.Add(glyph);
        move.BeginAnimation(TranslateTransform.XProperty, x);
        move.BeginAnimation(TranslateTransform.YProperty, y);
        scale.BeginAnimation(ScaleTransform.ScaleXProperty,
            new System.Windows.Media.Animation.DoubleAnimation(1, 0.55, duration));
        scale.BeginAnimation(ScaleTransform.ScaleYProperty,
            new System.Windows.Media.Animation.DoubleAnimation(1, 0.55, duration));
    }

    private const uint StatusTh32CsSnapshotProcess = 0x00000002;
    private const uint StatusProcessQueryLimited = 0x1000;
    private const uint StatusProcessVmRead = 0x0010;
    private const uint StatusPdhFmtDouble = 0x00000200;
    private const uint StatusPdhMoreData = 0x800007D2;
    private const int StatusSampleIntervalMs = 1000;
    private const int StatusHoverDelayMs = 350;
    private const int StatusSystemTopLimit = 3;

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool GetSystemTimes(out long idleTime, out long kernelTime, out long userTime);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool GlobalMemoryStatusEx(ref StatusMemoryStatus buffer);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern IntPtr CreateToolhelp32Snapshot(uint flags, uint processId);

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern bool Process32FirstW(IntPtr snapshot, ref StatusProcessEntry entry);

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern bool Process32NextW(IntPtr snapshot, ref StatusProcessEntry entry);

    // CloseHandle 的声明在 HudHost.cs（同一个 partial class），这里直接用，不重复声明

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern IntPtr OpenProcess(uint access, bool inherit, int processId);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool GetProcessTimes(IntPtr process, out long creation, out long exit,
        out long kernel, out long user);

    [DllImport("kernel32.dll")]
    private static extern uint GetCurrentProcessId();

    [DllImport("psapi.dll", SetLastError = true)]
    private static extern bool GetProcessMemoryInfo(IntPtr process, ref StatusProcessMemory counters, uint size);

    [DllImport("pdh.dll", EntryPoint = "PdhOpenQueryW", CharSet = CharSet.Unicode)]
    private static extern uint PdhOpenQuery(string dataSource, IntPtr userData, out IntPtr query);

    // 一律用 English 计数器：计数器路径在非英文系统上会本地化，只有这个入口稳定
    [DllImport("pdh.dll", EntryPoint = "PdhAddEnglishCounterW", CharSet = CharSet.Unicode)]
    private static extern uint PdhAddEnglishCounter(IntPtr query, string path, IntPtr userData, out IntPtr counter);

    [DllImport("pdh.dll")]
    private static extern uint PdhCollectQueryData(IntPtr query);

    [DllImport("pdh.dll", EntryPoint = "PdhGetFormattedCounterArrayW", CharSet = CharSet.Unicode)]
    private static extern uint PdhGetFormattedCounterArray(IntPtr counter, uint format, ref uint bufferSize,
        out uint itemCount, IntPtr buffer);

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    private struct StatusProcessEntry
    {
        public uint Size;
        public uint Usage;
        public uint Pid;
        public IntPtr DefaultHeapId;
        public uint ModuleId;
        public uint Threads;
        public uint ParentPid;
        public int PriClassBase;
        public uint Flags;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)]
        public string ExeFile;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct StatusMemoryStatus
    {
        public uint Length;
        public uint MemoryLoad;
        public ulong TotalPhys;
        public ulong AvailPhys;
        public ulong TotalPageFile;
        public ulong AvailPageFile;
        public ulong TotalVirtual;
        public ulong AvailVirtual;
        public ulong AvailExtendedVirtual;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct StatusProcessMemory
    {
        public uint Size;
        public uint PageFaultCount;
        public IntPtr PeakWorkingSet;
        public IntPtr WorkingSet;
        public IntPtr QuotaPeakPagedPool;
        public IntPtr QuotaPagedPool;
        public IntPtr QuotaPeakNonPagedPool;
        public IntPtr QuotaNonPagedPool;
        public IntPtr Pagefile;
        public IntPtr PeakPagefile;
    }

    // PDH_FMT_COUNTERVALUE 是 { DWORD CStatus; union {...} }，union 按 double 取 8 字节
    [StructLayout(LayoutKind.Sequential)]
    private struct StatusPdhValue
    {
        public uint Status;
        public double DoubleValue;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct StatusPdhItem
    {
        public IntPtr Name;
        public StatusPdhValue Value;
    }

    private sealed class StatusProcTime
    {
        public long Creation;
        public long Kernel;
        public long User;
    }

    private sealed class StatusRow
    {
        public int Pid;
        public string Name;
        public bool Internal;
        public double Cpu = double.NaN;
        public double Memory = double.NaN;
        public double Gpu = double.NaN;
        public double GpuMemory = double.NaN;
    }

    private sealed class StatusSnapshot
    {
        public double SystemCpu = double.NaN;
        public double RmtCpu = double.NaN;
        public double SystemMemory = double.NaN;
        public double RmtMemory = double.NaN;
        public double TotalMemory = double.NaN;
        public List<StatusRow> Rows = new List<StatusRow>();
        public double SystemGpu = double.NaN;
        public double RmtGpu = double.NaN;
        public double SystemGpuMemory = double.NaN;
        public double RmtGpuMemory = double.NaN;
        public bool GpuReady;
        public bool InternalComplete = true;
    }

    private sealed class StatusMetricControls
    {
        public string BoxName;
        public FrameworkElement Box;
        public System.Windows.Shapes.Path SystemPie;
        public System.Windows.Shapes.Path RmtPie;
        public FrameworkElement Selected;
    }

    private System.Threading.Timer statusSampler;
    private volatile bool statusRunning;
    private volatile bool statusWindowIdle;
    private int statusSampling;

    private TextBlock statusCpuBlock;
    private TextBlock statusGpuBlock;
    private TextBlock statusMemoryBlock;
    private Button statusDownloadsButton;
    private Button statusNotificationsButton;
    private FrameworkElement statusDetailPanel;
    private TextBlock statusDetailText;
    private string statusDetailMetric;

    private readonly Dictionary<FrameworkElement, string> statusMetricOfBox = new Dictionary<FrameworkElement, string>();
    private readonly Dictionary<string, StatusMetricControls> statusMetricControls = new Dictionary<string, StatusMetricControls>();
    private readonly Dictionary<int, string> statusMacroLabels = new Dictionary<int, string>();
    private readonly object statusMacroLock = new object();

    private DispatcherTimer statusHoverTimer;
    private string statusHoveredMetric;
    private string statusPinnedMetric;

    private StatusSnapshot statusSnapshot;
    private Dictionary<int, StatusProcTime> statusPrevTimes = new Dictionary<int, StatusProcTime>();
    private long statusPrevIdle;
    private long statusPrevTotal;

    private IntPtr statusPdhQuery = IntPtr.Zero;
    private IntPtr statusPdhGpu = IntPtr.Zero;
    private IntPtr statusPdhGpuMemoryDedicated = IntPtr.Zero;
    private IntPtr statusPdhGpuMemoryShared = IntPtr.Zero;
    private IntPtr statusPdhAdapterMemoryDedicated = IntPtr.Zero;
    private IntPtr statusPdhAdapterMemoryShared = IntPtr.Zero;
    private bool statusPdhLogged;
    private bool statusPdhCollectOk;

    // -------------------------------------------------------------------------
    // 入口：AHK 侧只有启停、计数、宏标签三条指令
    // -------------------------------------------------------------------------

    internal void StartStatusBar()
    {
        if (statusRunning)
            return;
        try
        {
            statusDetailPanel = FindControlByPath("StatusDetail") as FrameworkElement;
            statusDetailText = FindControlByPath("StatusDetailText") as TextBlock;
            statusCpuBlock = FindControlByPath("StatusCpu") as TextBlock;
            statusGpuBlock = FindControlByPath("StatusGpu") as TextBlock;
            statusMemoryBlock = FindControlByPath("StatusMemory") as TextBlock;
            statusDownloadsButton = FindControlByPath("StatusDownloads") as Button;
            statusNotificationsButton = FindControlByPath("StatusNotifications") as Button;
            // 在引擎中设置，避免 XAML 的主题字号下限把小字号重新抬大。
            double fontSize = Math.Max(9, statusCpuBlock == null ? 12
                : System.Windows.Documents.TextElement.GetFontSize(statusCpuBlock.Parent) - 2);
            foreach (TextBlock label in new[] { statusCpuBlock, statusGpuBlock, statusMemoryBlock, statusDetailText })
                if (label != null) label.FontSize = fontSize;
            if (statusDownloadsButton != null) statusDownloadsButton.FontSize = fontSize;
            if (statusNotificationsButton != null) statusNotificationsButton.FontSize = fontSize;

            statusDetailMetric = null;
            statusHoveredMetric = null;
            statusPinnedMetric = null;

            HookStatusMetric("StatusCpu", "cpu");
            HookStatusMetric("StatusGpu", "gpu");
            HookStatusMetric("StatusMemory", "memory");
            HookStatusMetric("StatusRunBox", "run", false);
            HookStatusMetric("StatusVariableMonitor", "variableMonitor", false);
            HookStatusMetric("StatusMacroMonitor", "macroMonitor", false);
            HookStatusMetric("StatusDownloads", "downloads", false);
            HookStatusMetric("StatusNotifications", "notifications", false);

            if (statusHoverTimer == null)
            {
                statusHoverTimer = new DispatcherTimer();
                statusHoverTimer.Interval = TimeSpan.FromMilliseconds(StatusHoverDelayMs);
                statusHoverTimer.Tick += StatusHoverTick;
            }

            statusRunning = true;
            // 窗口关掉就地收摊：AHK 的 OnWindowClosing 是从引擎 Closing 回调里进来的，
            // 那一刻再同步投递指令会和引擎互相等待，收尾放在这里最省事
            Window window = win;
            if (window != null)
            {
                window.Closed += StatusWindowClosed;
                window.StateChanged += delegate { UpdateStatusWindowIdle(); };
                window.IsVisibleChanged += delegate { UpdateStatusWindowIdle(); };
            }
            UpdateStatusWindowIdle();

            // 首帧先给一次读数，别让底栏挂着建窗时的占位串
            ThreadPool.QueueUserWorkItem(StatusSampleOnce);
            statusSampler = new System.Threading.Timer(StatusSampleOnce, null,
                StatusSampleIntervalMs, StatusSampleIntervalMs);
        }
        catch (Exception ex)
        {
            statusRunning = false;
            LogLine("error", "Engine:StatusBar", "StatusBar start failed: " + ex.Message);
        }
    }

    internal void StopStatusBar()
    {
        statusRunning = false;
        try
        {
            if (statusSampler != null)
            {
                statusSampler.Dispose();
                statusSampler = null;
            }
            if (statusHoverTimer != null)
                statusHoverTimer.Stop();
            statusHoveredMetric = null;
            statusPinnedMetric = null;
            statusDetailMetric = null;
            statusMetricOfBox.Clear();
            statusMetricControls.Clear();
            statusSnapshot = null;
            // 清掉上一轮的时间基线，否则窗口重开后第一帧会把整段空档算进 delta
            statusPrevTimes = new Dictionary<int, StatusProcTime>();
            statusPrevIdle = 0;
            statusPrevTotal = 0;
        }
        catch (Exception ex)
        {
            LogLine("warn", "Engine:StatusBar", "StatusBar stop failed: " + ex.Message);
        }
    }

    private void StatusWindowClosed(object sender, EventArgs e)
    {
        StopStatusBar();
    }

    // 下载/通知计数是 RMT 侧状态，没有变更通知，AHK 只在变化时推一条。
    // 不依赖 Start 先到：控件按需查找，先到就先写。
    internal void SetStatusBarCounts(string payload)
    {
        if (win == null || string.IsNullOrEmpty(payload))
            return;
        string[] parts = payload.Split('|');
        int downloads;
        int notifications;
        if (parts.Length < 2 || !int.TryParse(parts[0], out downloads) || !int.TryParse(parts[1], out notifications))
            return;
        if (statusDownloadsButton == null)
            statusDownloadsButton = FindControlByPath("StatusDownloads") as Button;
        if (statusNotificationsButton == null)
            statusNotificationsButton = FindControlByPath("StatusNotifications") as Button;
        SetStatusButtonCount(statusDownloadsButton, "StatusDownloadsCount", downloads);
        SetStatusButtonCount(statusNotificationsButton, "StatusNotificationsCount", notifications);
    }

    // 明细浮层要用的几个固定词，由 AHK 侧按当前语言推过来。
    // 引擎是常驻 .NET 进程，拿不到 AHK 的 GetLang，所以这里的文案不能写死中文。
    // 顺序：0=内存 1=系统 2=不可用 3=利用率 4=部分内部进程未计入 5=无数据
    private static readonly string[] StatusLocaleDefaults =
    {
        "\u5185\u5B58", "\u7CFB\u7EDF", "\u4E0D\u53EF\u7528",
        "\u5229\u7528\u7387", "\u90E8\u5206\u5185\u90E8\u8FDB\u7A0B\u672A\u8BA1\u5165", "\u65E0\u6570\u636E"
    };

    private string[] statusLocale = (string[])StatusLocaleDefaults.Clone();

    internal void SetStatusBarLocale(string payload)
    {
        string[] parts = string.IsNullOrEmpty(payload) ? new string[0] : payload.Split('\t');
        var next = (string[])StatusLocaleDefaults.Clone();
        for (int i = 0; i < next.Length && i < parts.Length; i++)
        {
            if (!string.IsNullOrEmpty(parts[i]))
                next[i] = parts[i];
        }
        statusLocale = next;
        if (statusDetailMetric != null)
            ApplyStatusDetail();
    }

    private string StatusLocale(int index)
    {
        string[] current = statusLocale;
        if (current != null && index >= 0 && index < current.Length && current[index] != null)
            return current[index];
        return StatusLocaleDefaults[index];
    }

    // pid=标签|pid=标签：宏类型-模块名-宏名，只有 AHK 的表结构知道
    internal void SetStatusBarLabels(string payload)
    {
        lock (statusMacroLock)
        {
            statusMacroLabels.Clear();
            if (string.IsNullOrEmpty(payload))
                return;
            foreach (string item in payload.Split('|'))
            {
                if (item.Length == 0)
                    continue;
                int split = item.IndexOf('=');
                if (split <= 0)
                    continue;
                int pid;
                if (!int.TryParse(item.Substring(0, split), out pid))
                    continue;
                statusMacroLabels[pid] = item.Substring(split + 1);
            }
        }
        // 明细正显示着就跟着刷新，标签是随宏启停变的
        if (statusDetailMetric != null)
            ApplyStatusDetail();
    }

    private void HookStatusMetric(string boxName, string metric, bool resourceMetric = true)
    {
        string controlName = resourceMetric ? boxName + "Box" : boxName;
        FrameworkElement box = FindControlByPath(controlName) as FrameworkElement;
        if (box == null)
            return;
        statusMetricOfBox[box] = metric;
        box.MouseEnter += StatusMetricMouseEnter;
        box.MouseLeave += StatusMetricMouseLeave;
        if (resourceMetric)
            box.MouseLeftButtonDown += StatusMetricMouseDown;

        var controls = new StatusMetricControls();
        controls.BoxName = controlName;
        controls.Box = box;
        controls.SystemPie = FindControlByPath(boxName + "SystemPie") as System.Windows.Shapes.Path;
        controls.RmtPie = FindControlByPath(boxName + "RmtPie") as System.Windows.Shapes.Path;
        controls.Selected = FindControlByPath(boxName + "Sel") as FrameworkElement;
        statusMetricControls[metric] = controls;
    }

    // -------------------------------------------------------------------------
    // 交互：悬停 350ms 出明细，移出即收；钉住常驻且同一时刻只钉一项
    // 全部在 UI 线程上，事件直接来自 WPF，不再绕 AHK 一圈
    // -------------------------------------------------------------------------

    private void StatusMetricMouseEnter(object sender, MouseEventArgs e)
    {
        var box = sender as FrameworkElement;
        if (box == null || !statusRunning)
            return;
        string metric;
        if (!statusMetricOfBox.TryGetValue(box, out metric))
            return;
        statusHoveredMetric = metric;
        if (statusHoverTimer != null)
        {
            statusHoverTimer.Stop();
            statusHoverTimer.Start();
        }
    }

    private void StatusMetricMouseLeave(object sender, MouseEventArgs e)
    {
        var box = sender as FrameworkElement;
        if (box == null)
            return;
        string metric;
        if (!statusMetricOfBox.TryGetValue(box, out metric))
            return;
        if (statusHoveredMetric == metric)
            statusHoveredMetric = null;
        if (statusHoverTimer != null)
            statusHoverTimer.Stop();
        // 钉住的那一项不跟着鼠标收
        if (statusPinnedMetric != null)
            return;
        if (statusDetailMetric == metric)
            HideStatusDetail();
    }

    private void StatusHoverTick(object sender, EventArgs e)
    {
        if (statusHoverTimer != null)
            statusHoverTimer.Stop();
        if (!statusRunning || statusHoveredMetric == null || statusPinnedMetric != null)
            return;
        ShowStatusDetail(statusHoveredMetric);
    }

    private void StatusMetricMouseDown(object sender, MouseButtonEventArgs e)
    {
        var box = sender as FrameworkElement;
        if (box == null || !statusRunning)
            return;
        string metric;
        if (!statusMetricOfBox.TryGetValue(box, out metric))
            return;
        e.Handled = true;
        ToggleStatusPin(metric);
    }

    private void ToggleStatusPin(string metric)
    {
        bool pin = statusPinnedMetric != metric;
        if (pin)
        {
            if (statusPinnedMetric != null)
                SetStatusPinVisual(statusPinnedMetric, false);
            statusPinnedMetric = metric;
            SetStatusPinVisual(metric, true);
            ShowStatusDetail(metric);
            return;
        }
        statusPinnedMetric = null;
        SetStatusPinVisual(metric, false);
        // 取消钉住时鼠标还停在这一项上就继续显示，等移出再收
        if (statusHoveredMetric != metric)
            HideStatusDetail();
    }

    private void SetStatusPinVisual(string metric, bool pinned)
    {
        StatusMetricControls controls;
        if (!statusMetricControls.TryGetValue(metric, out controls))
            return;
        // 选中状态只用背景表示，不再依赖图钉图标。
        if (controls.Selected != null)
            controls.Selected.Visibility = pinned ? Visibility.Visible : Visibility.Collapsed;
    }

    private void ShowStatusDetail(string metric)
    {
        StatusMetricControls controls;
        if (statusDetailPanel == null || statusDetailText == null)
            return;
        if (!statusMetricControls.TryGetValue(metric, out controls))
            return;
        statusDetailMetric = metric;
        statusDetailText.Text = ComposeStatusDetail(metric);
        statusDetailText.TextWrapping = metric == "notifications" ? TextWrapping.NoWrap : TextWrapping.Wrap;
        statusDetailPanel.Visibility = Visibility.Visible;
        // 先按自然宽度测量，再贴近目标；避免上次靠右的 Margin 把提示挤成两行。
        statusDetailPanel.Width = double.NaN;
        statusDetailPanel.Margin = new Thickness(0);
        double available = statusDetailPanel.Parent is FrameworkElement
            ? ((FrameworkElement)statusDetailPanel.Parent).ActualWidth - 16 : 460;
        statusDetailPanel.Measure(new Size(Math.Min(460, Math.Max(1, available)), double.PositiveInfinity));
        statusDetailPanel.Width = statusDetailPanel.DesiredSize.Width;
        // 定位仍在 AnchoredPanel：目标换成被悬停的那一项，之后跟着布局自己重贴
        AttachAnchoredPanel(statusDetailPanel, controls.BoxName);
    }

    private void HideStatusDetail()
    {
        statusDetailMetric = null;
        if (statusDetailPanel != null)
            statusDetailPanel.Visibility = Visibility.Collapsed;
    }

    // -------------------------------------------------------------------------
    // 采样：线程池里跑，结果整份投到 UI 线程
    // -------------------------------------------------------------------------

    private void StatusSampleOnce(object state)
    {
        if (!statusRunning)
            return;
        // 上一轮还没跑完就跳过这一轮：WMI/PDH 偶发卡住时不要堆线程
        if (Interlocked.Exchange(ref statusSampling, 1) == 1)
            return;
        try
        {
            if (statusWindowIdle)
                return;
            StatusSnapshot snapshot = CollectStatus();
            Window window = win;
            if (window == null)
                return;
            window.Dispatcher.BeginInvoke(new Action(delegate()
            {
                ApplyStatusSnapshot(snapshot);
            }));
        }
        catch (Exception ex)
        {
            // 每秒一次的采样失败只记 debug：通道默认不写 debug，避免刷屏。
            LogLine("debug", "Engine:StatusBar", "StatusBar sample failed: " + ex.Message);
        }
        finally
        {
            Interlocked.Exchange(ref statusSampling, 0);
        }
    }

    // 最小化/隐藏时不采样：这段时间的 delta 会被拉长成一段平均值，没有意义。
    // 状态由 UI 线程的事件维护，采样线程只读这一位 —— WPF 对象不能跨线程碰。
    private void UpdateStatusWindowIdle()
    {
        Window window = win;
        statusWindowIdle = window == null || !window.IsVisible || window.WindowState == WindowState.Minimized;
    }

    private void ApplyStatusSnapshot(StatusSnapshot snapshot)
    {
        if (!statusRunning || snapshot == null)
            return;
        try
        {
            statusSnapshot = snapshot;
            UpdateStatusPie("cpu", snapshot.RmtCpu, snapshot.SystemCpu);
            UpdateStatusPie("gpu", snapshot.RmtGpu, snapshot.SystemGpu);
            UpdateStatusPie("memory", StatusMemoryPercent(snapshot.RmtMemory, snapshot.TotalMemory),
                StatusMemoryPercent(snapshot.SystemMemory, snapshot.TotalMemory));
            // 明细正显示着就跟一次：钉住时数字与进程列表要能自己更新
            if (statusDetailMetric != null)
                ApplyStatusDetail();
        }
        catch (Exception ex)
        {
            LogLine("debug", "Engine:StatusBar", "StatusBar apply failed: " + ex.Message);
        }
    }

    private void ApplyStatusDetail()
    {
        if (statusDetailText == null || statusDetailMetric == null)
            return;
        statusDetailText.Text = ComposeStatusDetail(statusDetailMetric);
    }

    private StatusSnapshot CollectStatus()
    {
        var snapshot = new StatusSnapshot();

        Dictionary<int, StatusProcessEntry> processes = SnapshotStatusProcesses();
        HashSet<int> internalPids;
        bool internalComplete;
        ResolveStatusInternalPids(processes, out internalPids, out internalComplete);
        snapshot.InternalComplete = internalComplete;

        long idle;
        long kernel;
        long user;
        long totalDelta = 0;
        long idleDelta = 0;
        bool haveSystem = statusPrevTotal > 0;
        if (GetSystemTimes(out idle, out kernel, out user))
        {
            long total = kernel + user;
            if (haveSystem)
            {
                totalDelta = total - statusPrevTotal;
                idleDelta = idle - statusPrevIdle;
            }
            statusPrevIdle = idle;
            statusPrevTotal = total;
        }
        else
        {
            haveSystem = false;
        }

        double systemCpu = double.NaN;
        if (haveSystem && totalDelta > 0)
            systemCpu = ClampPercent(100.0 * (totalDelta - idleDelta) / totalDelta);

        // 一次遍历同时拿 CPU 时间与工作集：逐进程开句柄已经是这份代码最贵的部分
        var nextTimes = new Dictionary<int, StatusProcTime>(processes.Count);
        double rmtCpuDelta = 0;
        double rmtWorkingSet = 0;
        bool rmtCpuKnown = totalDelta > 0;
        bool rmtMemoryKnown = true;
        int internalCount = 0;

        foreach (KeyValuePair<int, StatusProcessEntry> pair in processes)
        {
            int pid = pair.Key;
            bool internalProc = internalPids.Contains(pid);
            // 工作集对全部进程都要：明细的「系统」段按内存排序取前三，没有全量就没有排序依据
            bool wantsMemory = true;
            IntPtr handle = OpenProcess(StatusProcessQueryLimited | StatusProcessVmRead, false, pid);
            if (handle == IntPtr.Zero)
            {
                // 受保护进程不给 VM_READ，退一步只取 CPU 时间
                handle = OpenProcess(StatusProcessQueryLimited, false, pid);
                wantsMemory = false;
                if (internalProc)
                    rmtMemoryKnown = false;
            }
            if (handle == IntPtr.Zero)
            {
                if (internalProc)
                {
                    rmtCpuKnown = false;
                    rmtMemoryKnown = false;
                }
                continue;
            }
            try
            {
                long creation;
                long exit;
                long procKernel;
                long procUser;
                if (!GetProcessTimes(handle, out creation, out exit, out procKernel, out procUser))
                {
                    if (internalPids.Contains(pid))
                    {
                        rmtCpuKnown = false;
                        rmtMemoryKnown = false;
                    }
                    continue;
                }
                var times = new StatusProcTime();
                times.Creation = creation;
                times.Kernel = procKernel;
                times.User = procUser;
                nextTimes[pid] = times;

                var row = new StatusRow();
                row.Pid = pid;
                row.Name = pair.Value.ExeFile;
                row.Internal = internalPids.Contains(pid);

                StatusProcTime previous;
                if (totalDelta > 0 && statusPrevTimes.TryGetValue(pid, out previous)
                    && previous.Creation == creation)
                {
                    long delta = (procKernel + procUser) - (previous.Kernel + previous.User);
                    if (delta < 0)
                        delta = 0;
                    row.Cpu = ClampPercent(100.0 * delta / totalDelta);
                    if (row.Internal)
                        rmtCpuDelta += delta;
                }
                else if (row.Internal)
                {
                    rmtCpuKnown = false;
                }

                if (wantsMemory)
                {
                    var counters = new StatusProcessMemory();
                    counters.Size = (uint)Marshal.SizeOf(typeof(StatusProcessMemory));
                    if (GetProcessMemoryInfo(handle, ref counters, counters.Size))
                    {
                        double workingSet = counters.WorkingSet.ToInt64();
                        row.Memory = workingSet;
                        if (internalProc)
                        {
                            rmtWorkingSet += workingSet;
                            internalCount++;
                        }
                    }
                    else if (internalProc)
                    {
                        rmtMemoryKnown = false;
                    }
                }
                snapshot.Rows.Add(row);
            }
            finally
            {
                CloseHandle(handle);
            }
        }
        statusPrevTimes = nextTimes;

        var memoryStatus = new StatusMemoryStatus();
        memoryStatus.Length = (uint)Marshal.SizeOf(typeof(StatusMemoryStatus));
        double usedMemory = double.NaN;
        double totalMemory = double.NaN;
        if (GlobalMemoryStatusEx(ref memoryStatus))
        {
            totalMemory = memoryStatus.TotalPhys;
            usedMemory = memoryStatus.TotalPhys - memoryStatus.AvailPhys;
        }

        double rmtCpu = rmtCpuKnown ? ClampPercent(100.0 * rmtCpuDelta / totalDelta) : double.NaN;
        double rmtMemory = (rmtMemoryKnown && internalCount > 0) ? rmtWorkingSet : double.NaN;

        CollectStatusPdh();
        CollectStatusGpu(snapshot, internalPids);
        CollectStatusGpuMemory(snapshot, internalPids);
        snapshot.RmtCpu = rmtCpu;
        snapshot.SystemCpu = systemCpu;
        snapshot.RmtMemory = rmtMemory;
        snapshot.SystemMemory = usedMemory;
        snapshot.TotalMemory = totalMemory;
        return snapshot;
    }

    private static Dictionary<int, StatusProcessEntry> SnapshotStatusProcesses()
    {
        var processes = new Dictionary<int, StatusProcessEntry>();
        IntPtr snapshot = CreateToolhelp32Snapshot(StatusTh32CsSnapshotProcess, 0);
        if (snapshot == IntPtr.Zero || snapshot == new IntPtr(-1))
            return processes;
        try
        {
            var entry = new StatusProcessEntry();
            entry.Size = (uint)Marshal.SizeOf(typeof(StatusProcessEntry));
            if (!Process32FirstW(snapshot, ref entry))
                return processes;
            do
            {
                processes[(int)entry.Pid] = entry;
                entry.Size = (uint)Marshal.SizeOf(typeof(StatusProcessEntry));
            }
            while (Process32NextW(snapshot, ref entry));
        }
        finally
        {
            CloseHandle(snapshot);
        }
        return processes;
    }

    // 内部进程 = 主程序与 daemon 的全部后代（Worker、更新器、WebView2 都在里面）。
    // 不靠 AHK 上报 pid：那需要在 Worker 启停处挂钩子，而父子关系本来就在快照里。
    private void ResolveStatusInternalPids(Dictionary<int, StatusProcessEntry> processes,
        out HashSet<int> internalPids, out bool complete)
    {
        internalPids = new HashSet<int>();
        complete = true;
        int self = (int)GetCurrentProcessId();
        int parent = 0;
        StatusProcessEntry selfEntry;
        if (processes.TryGetValue(self, out selfEntry))
            parent = (int)selfEntry.ParentPid;
        if (parent == 0 || !processes.ContainsKey(parent))
            complete = false;

        var children = new Dictionary<int, List<int>>();
        foreach (KeyValuePair<int, StatusProcessEntry> pair in processes)
        {
            int childParent = (int)pair.Value.ParentPid;
            if (childParent == 0)
                continue;
            List<int> list;
            if (!children.TryGetValue(childParent, out list))
            {
                list = new List<int>();
                children[childParent] = list;
            }
            list.Add(pair.Key);
        }

        var queue = new Queue<int>();
        internalPids.Add(self);
        queue.Enqueue(self);
        if (parent != 0)
        {
            internalPids.Add(parent);
            queue.Enqueue(parent);
        }
        while (queue.Count > 0)
        {
            List<int> kids;
            if (!children.TryGetValue(queue.Dequeue(), out kids))
                continue;
            for (int i = 0; i < kids.Count; i++)
            {
                if (internalPids.Add(kids[i]))
                    queue.Enqueue(kids[i]);
            }
        }
    }

    // GPU：\GPU Engine(*)\Utilization Percentage，实例名形如
    // pid_1234_luid_0x00000000_0x0000C3B4_phys_0_eng_0_engtype_3D
    private void CollectStatusGpu(StatusSnapshot snapshot, HashSet<int> internalPids)
    {
        snapshot.GpuReady = false;
        if (!statusPdhCollectOk || statusPdhGpu == IntPtr.Zero)
            return;

        List<KeyValuePair<string, double>> values = ReadStatusCounter(statusPdhGpu);
        if (values.Count == 0)
            return;

        // 同一个进程会在多个引擎上各占一份（3D、Copy、VideoDecode…），分进程相加会超过 100，
        // 所以「单个进程」只取最忙的那个引擎；而整机 / RMT 的总量必须按引擎求和后取最大值，
        // 否则多进程同时吃 GPU 时总量会被低估（任务管理器就是这个口径）。
        var perPidEngine = new Dictionary<string, double>();
        var engineTotal = new Dictionary<string, double>();
        var engineInternal = new Dictionary<string, double>();
        for (int i = 0; i < values.Count; i++)
        {
            Match match = Regex.Match(values[i].Key, "^pid_(\\d+)_(.+)$");
            if (!match.Success)
                continue;
            int pid;
            if (!int.TryParse(match.Groups[1].Value, out pid))
                continue;
            double value = values[i].Value;
            if (double.IsNaN(value) || value < 0)
                continue;
            string engine = match.Groups[2].Value;

            string key = pid.ToString(CultureInfo.InvariantCulture) + "\u0000" + engine;
            perPidEngine[key] = (perPidEngine.ContainsKey(key) ? perPidEngine[key] : 0) + value;
            engineTotal[engine] = (engineTotal.ContainsKey(engine) ? engineTotal[engine] : 0) + value;
            if (internalPids.Contains(pid))
                engineInternal[engine] = (engineInternal.ContainsKey(engine) ? engineInternal[engine] : 0) + value;
        }

        var perPidPeak = new Dictionary<int, double>();
        foreach (KeyValuePair<string, double> pair in perPidEngine)
        {
            int split = pair.Key.IndexOf('\u0000');
            if (split <= 0)
                continue;
            int pid;
            if (!int.TryParse(pair.Key.Substring(0, split), out pid))
                continue;
            double peak;
            perPidPeak.TryGetValue(pid, out peak);
            perPidPeak[pid] = Math.Max(peak, pair.Value);
        }

        double total = 0;
        foreach (KeyValuePair<string, double> pair in engineTotal)
            total = Math.Max(total, pair.Value);
        double ours = 0;
        foreach (KeyValuePair<string, double> pair in engineInternal)
            ours = Math.Max(ours, pair.Value);

        // 一个可用实例都没有时不算「有数据」，否则底栏会显示 0% 而不是不可用
        if (engineTotal.Count == 0)
            return;

        foreach (StatusRow row in snapshot.Rows) {
            double peak;
            // GPU 计数器有效时，未登记引擎实例的进程表示没有 GPU 活动。
            row.Gpu = perPidPeak.TryGetValue(row.Pid, out peak) ? ClampPercent(peak) : 0;
        }

        snapshot.SystemGpu = ClampPercent(total);
        // 有 GPU 数据但内部进程一点没占：那是 0，不是「不可用」
        snapshot.RmtGpu = ClampPercent(ours);
        snapshot.GpuReady = true;
    }

    private void CollectStatusGpuMemory(StatusSnapshot snapshot, HashSet<int> internalPids)
    {
        if (!statusPdhCollectOk)
            return;
        var dedicated = ReadStatusCounter(statusPdhGpuMemoryDedicated);
        var shared = ReadStatusCounter(statusPdhGpuMemoryShared);
        if (dedicated.Count > 0 && shared.Count > 0) {
            var perPid = new Dictionary<int, double>();
            foreach (var values in new[] { dedicated, shared }) {
                foreach (var value in values) {
                    Match match = Regex.Match(value.Key, @"^pid_(\d+)_");
                    int pid;
                    if (!match.Success || !int.TryParse(match.Groups[1].Value, out pid)
                        || double.IsNaN(value.Value) || value.Value < 0)
                        continue;
                    perPid[pid] = (perPid.ContainsKey(pid) ? perPid[pid] : 0) + value.Value;
                }
            }
            snapshot.RmtGpuMemory = 0;
            foreach (var pair in perPid)
                if (internalPids.Contains(pair.Key)) snapshot.RmtGpuMemory += pair.Value;
            foreach (StatusRow row in snapshot.Rows) {
                double bytes;
                row.GpuMemory = perPid.TryGetValue(row.Pid, out bytes) ? bytes : 0;
            }
        }
        var adapterDedicated = ReadStatusCounter(statusPdhAdapterMemoryDedicated);
        var adapterShared = ReadStatusCounter(statusPdhAdapterMemoryShared);
        if (adapterDedicated.Count > 0 && adapterShared.Count > 0) {
            snapshot.SystemGpuMemory = 0;
            foreach (var values in new[] { adapterDedicated, adapterShared })
                foreach (var value in values)
                    if (!double.IsNaN(value.Value) && value.Value >= 0)
                        snapshot.SystemGpuMemory += value.Value;
        }
    }

    // 每个周期只采集一次 GPU 查询，避免重复采集让速率窗口错位。
    // 首个周期速率型计数器还没有基线，采出来是无效值，底栏那一秒显示不可用。
    private void CollectStatusPdh()
    {
        EnsureStatusPdhQuery();
        statusPdhCollectOk = statusPdhQuery != IntPtr.Zero && PdhCollectQueryData(statusPdhQuery) == 0;
    }

    private void EnsureStatusPdhQuery()
    {
        if (statusPdhQuery != IntPtr.Zero)
            return;
        IntPtr query;
        if (PdhOpenQuery(null, IntPtr.Zero, out query) != 0)
        {
            // 失败会每秒重试一次，日志只留一条就够
            if (!statusPdhLogged)
            {
                statusPdhLogged = true;
                LogLine("warn", "Engine:StatusBar", "StatusBar PDH query open failed");
            }
            return;
        }
        statusPdhQuery = query;
        statusPdhGpu = AddStatusPdHCounter(query, @"\GPU Engine(*)\Utilization Percentage");
        statusPdhGpuMemoryDedicated = AddStatusPdHCounter(query, @"\GPU Process Memory(*)\Dedicated Usage");
        statusPdhGpuMemoryShared = AddStatusPdHCounter(query, @"\GPU Process Memory(*)\Shared Usage");
        statusPdhAdapterMemoryDedicated = AddStatusPdHCounter(query, @"\GPU Adapter Memory(*)\Dedicated Usage");
        statusPdhAdapterMemoryShared = AddStatusPdHCounter(query, @"\GPU Adapter Memory(*)\Shared Usage");
        // 这里不垫采集：速率型计数器要两个有间隔的样本，紧接着再采一次只会拿到无效值
    }

    private IntPtr AddStatusPdHCounter(IntPtr query, string path)
    {
        IntPtr counter;
        uint status = PdhAddEnglishCounter(query, path, IntPtr.Zero, out counter);
        if (status != 0)
        {
            LogLine("warn", "Engine:StatusBar", "StatusBar PDH counter failed (" + status.ToString(CultureInfo.InvariantCulture) + "): " + path);
            return IntPtr.Zero;
        }
        return counter;
    }

    private List<KeyValuePair<string, double>> ReadStatusCounter(IntPtr counter)
    {
        var values = new List<KeyValuePair<string, double>>();
        if (counter == IntPtr.Zero)
            return values;

        uint size = 0;
        uint count = 0;
        uint status = PdhGetFormattedCounterArray(counter, StatusPdhFmtDouble, ref size, out count, IntPtr.Zero);
        if (status != StatusPdhMoreData || size == 0 || size > int.MaxValue || count == 0)
            return values;

        int capacity = (int)size;
        IntPtr buffer = Marshal.AllocHGlobal(capacity);
        try
        {
            status = PdhGetFormattedCounterArray(counter, StatusPdhFmtDouble, ref size, out count, buffer);
            if (status != 0 || size > capacity)
                return values;
            return ParseStatusCounterBuffer(buffer, (int)size, count);
        }
        finally
        {
            Marshal.FreeHGlobal(buffer);
        }
    }

    private static List<KeyValuePair<string, double>> ParseStatusCounterBuffer(IntPtr buffer, int size, uint count)
    {
        var values = new List<KeyValuePair<string, double>>();
        int stride = Marshal.SizeOf(typeof(StatusPdhItem));
        if (buffer == IntPtr.Zero || size < stride || count == 0 || count > (uint)(size / stride))
            return values;
        // PDH 返回固定长度结构数组，后面还有实例名字符串；总字节数/count 不是结构步长。
        long start = buffer.ToInt64();
        long namesStart = start + (long)count * stride;
        long end = start + size;
        for (uint i = 0; i < count; i++)
        {
            IntPtr address = new IntPtr(start + (long)i * stride);
            var item = (StatusPdhItem)Marshal.PtrToStructure(address, typeof(StatusPdhItem));
            // PDH_CSTATUS_VALID_DATA / PDH_CSTATUS_NEW_DATA 都是有效采样。
            if (item.Value.Status > 1)
                continue;
            long nameAddress = item.Name.ToInt64();
            if (nameAddress < namesStart || nameAddress >= end || (nameAddress - start) % 2 != 0)
                continue;
            // 限定在本次分配的缓冲区内找终止符，避免损坏的指针或字符串越界读取。
            int available = (int)((end - nameAddress) / 2);
            int length = 0;
            while (length < available && Marshal.ReadInt16(item.Name, length * 2) != 0)
                length++;
            if (length == 0 || length == available)
                continue;
            string name = Marshal.PtrToStringUni(item.Name, length);
            values.Add(new KeyValuePair<string, double>(name, item.Value.DoubleValue));
        }
        return values;
    }

    // -------------------------------------------------------------------------
    // 明细文本
    // -------------------------------------------------------------------------

    private string ComposeStatusDetail(string metric)
    {
        if (metric != "cpu" && metric != "gpu" && metric != "memory")
        {
            StatusMetricControls controls;
            return statusMetricControls.TryGetValue(metric, out controls)
                ? controls.Box.Tag as string ?? "" : "";
        }
        string title = metric == "gpu" ? "GPU" : (metric == "cpu" ? "CPU" : StatusLocale(0));
        StatusSnapshot snapshot = statusSnapshot;
        if (snapshot == null || snapshot.Rows.Count == 0)
            return title + "\n" + StatusLocale(2);

        var mine = new List<StatusRow>();
        var others = new List<StatusRow>();
        for (int i = 0; i < snapshot.Rows.Count; i++)
        {
            StatusRow row = snapshot.Rows[i];
            if (row.Internal)
                mine.Add(row);
            else
                others.Add(row);
        }

        Dictionary<int, string> labels;
        lock (statusMacroLock)
            labels = new Dictionary<int, string>(statusMacroLabels);

        var text = new System.Text.StringBuilder();
        double rmt = metric == "cpu" ? snapshot.RmtCpu : (metric == "gpu" ? snapshot.RmtGpu
            : StatusMemoryPercent(snapshot.RmtMemory, snapshot.TotalMemory));
        double system = metric == "cpu" ? snapshot.SystemCpu : (metric == "gpu" ? snapshot.SystemGpu
            : StatusMemoryPercent(snapshot.SystemMemory, snapshot.TotalMemory));
        text.Append(title).Append(metric == "gpu" ? " " + StatusLocale(3) + "  " : "  ")
            .Append(FormatStatusPercent(rmt)).Append(" / ").Append(FormatStatusPercent(system));
        // 分组顺序跟底栏读数一致：RMT 在前，系统在后。
        // 单位必须与 metric 一致：之前这里一律按内存格式化，导致 CPU / GPU 明细下
        // 分组的汇总量显示成 MB/GB，和它下面逐进程的百分比对不上。
        string rmtHeader = "RMT  " + FormatStatusMetricValue(metric
            , snapshot.RmtCpu, snapshot.RmtGpu, snapshot.RmtMemory, snapshot.RmtGpuMemory, snapshot.TotalMemory);
        string systemHeader = StatusLocale(1) + "  " + FormatStatusMetricValue(metric
            , snapshot.SystemCpu, snapshot.SystemGpu, snapshot.SystemMemory, snapshot.SystemGpuMemory, snapshot.TotalMemory);
        AppendStatusDetailSection(text, rmtHeader, mine, metric, labels, 0);
        AppendStatusDetailSection(text, systemHeader, others, metric, labels, StatusSystemTopLimit);
        if (!snapshot.InternalComplete)
            text.Append("\n\n").Append(StatusLocale(4));
        return text.ToString();
    }

    private void AppendStatusDetailSection(System.Text.StringBuilder text, string header, List<StatusRow> rows,
        string metric, Dictionary<int, string> labels, int limit)
    {
        text.Append("\n\n").Append(header);
        var sorted = new List<StatusRow>(rows);
        sorted.Sort(delegate(StatusRow left, StatusRow right)
        {
            return StatusRowValue(right, metric).CompareTo(StatusRowValue(left, metric));
        });
        // 没有可用值的排最后：NaN 比任何数都小，降序时自然落到末尾
        int shown = 0;
        for (int i = 0; i < sorted.Count; i++)
        {
            StatusRow row = sorted[i];
            double value = StatusRowValue(row, metric);
            if (double.IsNaN(value) && !row.Internal && !(metric == "gpu" && row.GpuMemory > 0))
                continue;
            if (limit > 0 && shown >= limit)
                break;
            shown++;
            string label;
            string line = row.Name + " (" + row.Pid.ToString(CultureInfo.InvariantCulture) + ")";
            if (row.Internal && labels.TryGetValue(row.Pid, out label) && !string.IsNullOrEmpty(label))
                line += " [" + label + "]";
            line += "  ";
            line += metric == "gpu" ? FormatStatusMemory(row.GpuMemory)
                : (metric == "memory" ? FormatStatusMemory(value) : FormatStatusPercent(value));
            text.Append("\n").Append(line);
        }
        if (shown == 0)
            text.Append("\n").Append(StatusLocale(5));
    }

    private static double StatusRowValue(StatusRow row, string metric)
    {
        if (metric == "gpu")
            return row.Gpu;
        if (metric == "memory")
            return row.Memory;
        return row.Cpu;
    }

    // -------------------------------------------------------------------------
    // 格式化：数字一律用不变文化，别让系统区域设置把小数点变成逗号
    // -------------------------------------------------------------------------

    private void UpdateStatusPie(string metric, double rmt, double system)
    {
        StatusMetricControls controls;
        if (!statusMetricControls.TryGetValue(metric, out controls))
            return;
        if (controls.SystemPie != null) {
            controls.SystemPie.Data = StatusPieGeometry(system);
            var brush = new SolidColorBrush(StatusLoadColor(system));
            brush.Freeze();
            controls.SystemPie.Fill = brush;
        }
        // RMT 是系统总占用的一部分，蓝色覆盖橙色中的 RMT 部分，避免重复计数。
        double visibleRmt = double.IsNaN(system) ? rmt : Math.Min(rmt, system);
        if (controls.RmtPie != null)
            controls.RmtPie.Data = StatusPieGeometry(visibleRmt);
        System.Windows.Automation.AutomationProperties.SetHelpText(controls.Box,
            "RMT " + FormatStatusPercent(rmt) + " / " + StatusLocale(1) + " " + FormatStatusPercent(system));
    }

    private static double StatusMemoryPercent(double bytes, double total)
    {
        return double.IsNaN(bytes) || double.IsNaN(total) || total <= 0
            ? double.NaN : ClampPercent(bytes / total * 100);
    }

    private static Color StatusLoadColor(double percent)
    {
        percent = double.IsNaN(percent) ? 0 : ClampPercent(percent);
        Color green = Color.FromRgb(0x22, 0xC5, 0x5E);
        Color yellow = Color.FromRgb(0xEA, 0xB3, 0x08);
        Color red = Color.FromRgb(0xEF, 0x44, 0x44);
        Color from = percent <= 80 ? green : yellow;
        Color to = percent <= 80 ? yellow : red;
        double amount = percent <= 80 ? percent / 80 : (percent - 80) / 20;
        return Color.FromRgb((byte)Math.Round(from.R + (to.R - from.R) * amount),
            (byte)Math.Round(from.G + (to.G - from.G) * amount),
            (byte)Math.Round(from.B + (to.B - from.B) * amount));
    }

    private static Geometry StatusPieGeometry(double percent)
    {
        percent = ClampPercent(percent);
        if (double.IsNaN(percent) || percent <= 0)
            return null;
        if (percent >= 100) {
            var circle = new EllipseGeometry(new Point(9, 9), 9, 9);
            circle.Freeze();
            return circle;
        }
        double radians = percent * Math.PI / 50 - Math.PI / 2;
        var geometry = new StreamGeometry();
        using (StreamGeometryContext context = geometry.Open()) {
            context.BeginFigure(new Point(9, 9), true, true);
            context.LineTo(new Point(9, 0), true, false);
            context.ArcTo(new Point(9 + 9 * Math.Cos(radians), 9 + 9 * Math.Sin(radians)),
                new Size(9, 9), 0, percent > 50, SweepDirection.Clockwise, true, false);
        }
        geometry.Freeze();
        return geometry;
    }

    private void SetStatusButtonCount(Button button, string countName, int count)
    {
        if (button == null)
            return;
        TextBlock badge = FindControlByPath(countName) as TextBlock;
        if (badge != null)
        {
            badge.Text = count > 99 ? "99+" : count.ToString(CultureInfo.InvariantCulture);
            badge.Visibility = count > 0 ? Visibility.Visible : Visibility.Collapsed;
        }
        // 浮层从 Tag 读取本地化文案，只替换末尾计数。
        string tip = button.Tag as string;
        if (tip != null)
        {
            int split = tip.LastIndexOf(' ');
            if (split >= 0)
                button.Tag = tip.Substring(0, split + 1) + count.ToString(CultureInfo.InvariantCulture);
        }
    }

    private static double ClampPercent(double value)
    {
        if (double.IsNaN(value))
            return double.NaN;
        if (value < 0)
            return 0;
        if (value > 100)
            return 100;
        return value;
    }

    // 明细里「汇总量」的格式化：单位必须跟着 metric 走，和逐进程行保持一致。
    //   cpu    → 百分比（RmtCpu / SystemCpu）
    //   gpu    → 显存占用（GpuMemory），没有显存数据时退回百分比
    //   memory → 工作集（Bytes）
    private string FormatStatusMetricValue(string metric, double cpu, double gpu,
        double memoryBytes, double gpuMemoryBytes, double totalMemory)
    {
        if (metric == "memory")
        {
            // 与逐进程行一致：内存显示绝对占用，不显示占比。
            return FormatStatusMemory(memoryBytes);
        }
        if (metric == "gpu")
        {
            if (gpuMemoryBytes > 0)
                return FormatStatusMemory(gpuMemoryBytes);
            return FormatStatusPercent(gpu);
        }
        return FormatStatusPercent(cpu);
    }

    private string FormatStatusPercent(double value)
    {
        if (double.IsNaN(value))
            return "不可用";
        return ClampPercent(value).ToString("0.0", CultureInfo.InvariantCulture) + "%";
    }

    private string FormatStatusMemory(double bytes)
    {
        if (double.IsNaN(bytes) || bytes < 0)
            return "不可用";
        if (bytes >= 1073741824)
            return (bytes / 1073741824).ToString("0.0", CultureInfo.InvariantCulture) + " GB";
        return (bytes / 1048576).ToString("0.0", CultureInfo.InvariantCulture) + " MB";
    }

}
