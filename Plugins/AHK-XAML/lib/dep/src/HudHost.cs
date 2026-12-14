// =============================================================================
// HUD：「输出 → 悬浮显示」的窗口侧实现
//
// 职责划分
//   AHK 侧提供数据（文本）与配置（位置模式/锚点/坐标/最大宽度）；
//   布局、尺寸、定位、跟随目标窗口与拖动由本文件实现。
//
// 布局置于引擎侧的原因
//   XAMLHost.Update 为 SendMessage 同步调用，AHK 侧获取尺寸/位置须等待 WPF 布局
//   完成，多悬浮窗时串行累加。此处文本更新经 BeginInvoke 合并后 WndProc 立即返回；
//   尺寸由 SizeToContent 计算，锚点在 SizeChanged 中重算，AHK 不参与布局。
//
// 指令（AHK → 引擎，复用 XAMLHost.Update 的 IPC）
//   HUD|Bind|mode;anchor;x;y;targetHwnd;maxWidth;shmName    创建或更新配置
//        mode 0 固定于 x,y（DIP）  1 整屏锚点  2 跟随 targetHwnd
//   HUD|Text|<文本>                                         异步合并更新文本
//
// 事件（引擎 → AHK）
//   EVENT|<winId>|Window|HudMoved|<x>,<y>                   拖动结束回传；跟随模式为锚点偏移，固定模式为屏幕坐标（DIP）
// =============================================================================
using System;
using System.Globalization;
using System.Runtime.InteropServices;
using System.Text;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Interop;
using System.Windows.Media;
using System.Windows.Threading;

public partial class AhkWpfEngine
{
    private sealed class HudInfo
    {
        public TextBlock Text;
        public FrameworkElement Area;
        public int Mode;                       // 0 固定坐标  1 整屏  2 跟随窗口
        public int Anchor = 6;                 // 0 左上 … 8 右下
        public double X, Y;                    // Mode=0 时的绝对坐标（DIP）
        public double OffX, OffY;              // Mode=1/2 时的锚点偏移（DIP）
        public IntPtr Target = IntPtr.Zero;
        public double MaxWidth = 420;
        public bool UserMoved;                 // 固定坐标模式下已拖动过（跟随模式不再使用：偏移由逐帧吸收维护）
        public bool TextQueued;
        public string PendingText;
        public bool ReposQueued;
        public bool Positioned;                // 已成功定位过；首帧前允许回退到整屏
        public bool SizeMode;                  // 已切换为宽度固定、高度自适应
        public double LastLeft, LastTop;       // 最近一次由引擎设定的位置
        public double LastWinX, LastWinY;      // 上一帧目标窗口左上角：区分「窗口自己动」与「有人搬了悬浮窗」
        public bool HasLastWin;
        public IntPtr SharedPtr;               // 文本槽视图：AHK 写入，此处读取
    }

    private HudInfo _hud;
    private IntPtr _hudHook;
    private HudHookProc _hudHookProc;
    private DispatcherTimer _hudTimer;

    private delegate void HudHookProc(IntPtr hWinEventHook, uint eventType, IntPtr hwnd,
        int idObject, int idChild, uint dwEventThread, uint dwmsEventTime);

    [DllImport("user32.dll")]
    private static extern IntPtr SetWinEventHook(uint eventMin, uint eventMax, IntPtr hmodWinEventProc,
        HudHookProc lpfnWinEventProc, uint idProcess, uint idThread, uint dwFlags);

    [DllImport("user32.dll")]
    private static extern bool UnhookWinEvent(IntPtr hWinEventHook);

    [DllImport("user32.dll", EntryPoint = "IsIconic")]
    private static extern bool HudIsIconic(IntPtr hWnd);

    // 可见边框（不含 Win10/11 的隐形调整边）；失败时回退 GetWindowRect
    [DllImport("dwmapi.dll", EntryPoint = "DwmGetWindowAttribute")]
    private static extern int HudDwmGetWindowAttribute(IntPtr hwnd, int attr, out RECT value, int size);

    private const uint HUD_EVENT_LOCATIONCHANGE = 0x800B;

    // ---- 共享内存文本通道 ----
    // AHK 写入映射区后以 PostMessage 唤醒本窗口；此处只读不阻塞，
    // AHK 侧无需等待 SendMessage 回执，多窗口时开销不线性累加。
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern IntPtr OpenFileMappingW(uint dwDesiredAccess, bool bInheritHandle, string lpName);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern IntPtr MapViewOfFile(IntPtr hFileMappingObject, uint dwDesiredAccess,
        uint dwFileOffsetHigh, uint dwFileOffsetLow, UIntPtr dwNumberOfBytesToMap);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool UnmapViewOfFile(IntPtr lpBaseAddress);

    [DllImport("kernel32.dll", SetLastError = true)]
    private static extern bool CloseHandle(IntPtr hObject);

    [DllImport("user32.dll", CharSet = CharSet.Unicode)]
    private static extern uint RegisterWindowMessageW(string lpString);

    private const uint HUD_FILE_MAP_READ = 0x0004;

    private static uint _wmHudText = 0;

    // 双方以同一注册名获取同一消息 ID
    private static uint WmHudText
    {
        get
        {
            if (_wmHudText == 0)
                _wmHudText = RegisterWindowMessageW("RMT_HUD_TEXT");
            return _wmHudText;
        }
    }

    // ---------------------------------------------------------------
    // 指令入口
    // ---------------------------------------------------------------
    private void HudProcess(string op, string value)
    {
        if (op == "Bind")
        {
            HudBind(value);
            return;
        }
        if (op == "Text")
        {
            HudSetText(value);
            return;
        }
        if (op == "Detach")
        {
            HudStopFollow();
            HudUnhook();
            _hud = null;
            return;
        }
    }

    // ---------------------------------------------------------------
    // 配置：mode;anchor;x;y;targetHwnd;maxWidth;shmName
    // ---------------------------------------------------------------
    private void HudBind(string value)
    {
        HudInfo info = HudEnsure();
        if (info == null)
            return;

        int mode = 2, anchor = 6;
        double x = 0, y = 0, maxw = 420;
        IntPtr target = IntPtr.Zero;
        string shmName = "";

        try
        {
            string[] p = (value == null ? "" : value).Split(';');
            if (p.Length > 0) int.TryParse(p[0], out mode);
            if (p.Length > 1) int.TryParse(p[1], out anchor);
            if (p.Length > 2) HudParseDouble(p[2], out x);
            if (p.Length > 3) HudParseDouble(p[3], out y);
            if (p.Length > 4 && p[4].Length > 0)
            {
                long h = 0;
                if (long.TryParse(p[4], NumberStyles.Integer, CultureInfo.InvariantCulture, out h))
                    target = new IntPtr(h);
            }
            if (p.Length > 5) HudParseDouble(p[5], out maxw);
            if (p.Length > 6) shmName = p[6];
        }
        catch { }

        HudAttachShared(info, shmName);

        if (mode < 0 || mode > 2) mode = 2;
        if (anchor < 0 || anchor > 8) anchor = 6;
        if (maxw < 80) maxw = 80;
        if (maxw > 2000) maxw = 2000;

        info.Mode = mode;
        info.Anchor = anchor;
        info.X = x;
        info.Y = y;
        info.OffX = (mode == 0) ? 0 : x;
        info.OffY = (mode == 0) ? 0 : y;
        info.Target = target;
        info.MaxWidth = maxw;
        info.UserMoved = false;
        info.Positioned = false;
        info.HasLastWin = false;

        if (info.Text != null)
        {
            try { info.Text.MaxWidth = maxw; } catch { }
        }

        HudHook(info);

        if (mode == 0)
        {
            try
            {
                win.Left = x;
                win.Top = y;
                info.LastLeft = x;
                info.LastTop = y;
                info.Positioned = true;
            }
            catch { }
        }
        else
        {
            // 首次定位允许回退到整屏：宏启动时目标窗口可能尚不可枚举
            HudReposition(info, true);
        }
        // 跟随交给定时器：目标窗口移动与用户拖动都由「偏差吸收」处理，不需要拖动状态
        HudStartFollow();
    }

    private static void HudParseDouble(string s, out double v)
    {
        v = 0;
        if (s == null)
            return;
        double.TryParse(s, NumberStyles.Float, CultureInfo.InvariantCulture, out v);
    }

    // ---------------------------------------------------------------
    // 文本：异步合并，同一帧内多次调用仅最后一次生效
    // ---------------------------------------------------------------
    private void HudSetText(string text)
    {
        HudInfo info = HudEnsure();
        if (info == null || info.Text == null)
            return;

        info.PendingText = (text == null) ? "" : text;
        if (info.TextQueued)
            return;
        info.TextQueued = true;

        try
        {
            // 使用 Normal 而非 Background：Background 排在渲染之后，窗口繁忙时更新
            // 会被延后，表现为显示偶发跳变。Normal 在渲染前执行。
            win.Dispatcher.BeginInvoke(DispatcherPriority.Normal, new Action(delegate()
            {
                info.TextQueued = false;
                if (info.Text == null)
                    return;
                string t = info.PendingText;
                if (t == null)
                    return;
                try
                {
                    if (!object.Equals(info.Text.Text, t))
                        info.Text.Text = t;
                    HudUpdateWidth(info, t);
                }
                catch { }
            }));
        }
        catch
        {
            info.TextQueued = false;
        }
    }

    // ---------------------------------------------------------------
    // 共享内存：挂接 / 读取 / 清理
    // 槽格式：+0 = 字节数(UInt32)，+4 = UTF-8 文本
    // ---------------------------------------------------------------
    private void HudAttachShared(HudInfo info, string name)
    {
        HudDetachShared(info);
        if (info == null || string.IsNullOrEmpty(name))
            return;
        try
        {
            IntPtr h = OpenFileMappingW(HUD_FILE_MAP_READ, false, name);
            if (h == IntPtr.Zero)
                return;
            IntPtr p = MapViewOfFile(h, HUD_FILE_MAP_READ, 0, 0, UIntPtr.Zero);
            CloseHandle(h);
            if (p != IntPtr.Zero)
                info.SharedPtr = p;
        }
        catch { }
    }

    private static void HudDetachShared(HudInfo info)
    {
        if (info == null || info.SharedPtr == IntPtr.Zero)
            return;
        try { UnmapViewOfFile(info.SharedPtr); } catch { }
        info.SharedPtr = IntPtr.Zero;
    }

    private string HudReadSharedText()
    {
        HudInfo info = _hud;
        if (info == null || info.SharedPtr == IntPtr.Zero)
            return null;
        try
        {
            int len = Marshal.ReadInt32(info.SharedPtr, 0);
            if (len <= 0 || len > 65000)
                return null;
            byte[] buf = new byte[len];
            Marshal.Copy(new IntPtr(info.SharedPtr.ToInt64() + 4), buf, 0, len);
            return Encoding.UTF8.GetString(buf);
        }
        catch { return null; }
    }

    // 唤醒消息处理：读取一帧，经 BeginInvoke 合并路径更新
    private void HudRefreshFromShared()
    {
        string t = HudReadSharedText();
        if (t != null)
            HudSetText(t);
    }

    // ---------------------------------------------------------------
    // 通用异步更新通道（非 HUD 窗口使用）
    //
    // 指令流水等每秒数十次的更新若走 SendMessage，每次均须等待本进程处理完成，
    // 引擎繁忙时该等待会阻塞调用方主线程，并影响其定时任务（如悬浮窗刷新）。
    // 改为：AHK 写共享内存 → PostMessage 唤醒 → 本进程读取。
    // ---------------------------------------------------------------
    private const int AsyncSlotSize = 4 * 1024 * 1024;
    private const uint AsyncMapWrite = 0x0002;
    private IntPtr _asyncShared;
    private int _asyncSharedVersion;

    private void XamlAttachAsync(string name)
    {
        XamlDetachAsync();
        if (string.IsNullOrEmpty(name))
            return;
        try
        {
            // 旧宿主的槽仍按只读打开，3 版槽需要写入完成序号。
            bool sharedCompletion = name.StartsWith("RMT_XAU_V3_", StringComparison.Ordinal);
            uint access = sharedCompletion ? HUD_FILE_MAP_READ | AsyncMapWrite : HUD_FILE_MAP_READ;
            IntPtr h = OpenFileMappingW(access, false, name);
            if (h == IntPtr.Zero)
                return;
            UIntPtr viewSize = sharedCompletion ? new UIntPtr(AsyncSlotSize + 16) : UIntPtr.Zero;
            IntPtr p = MapViewOfFile(h, access, 0, 0, viewSize);
            CloseHandle(h);
            if (p == IntPtr.Zero)
                return;
            _asyncShared = p;
            // 仅新宿主协商重投协议；旧宿主继续使用原来的版本标记与消息格式。
            _asyncSharedVersion = name.StartsWith("RMT_XAU_V3_R4_", StringComparison.Ordinal) ? 4 : sharedCompletion ? 3 : 2;
            if (sharedCompletion)
            {
                Marshal.WriteInt32(p, AsyncSlotSize + 8, 0);
                if (_asyncSharedVersion == 4)
                    Marshal.WriteInt32(p, AsyncSlotSize + 12, 0);
                Marshal.WriteInt32(p, AsyncSlotSize + 4, _asyncSharedVersion);
            }
            else
            {
                SendToAhkAsync("EVENT|" + winId + "|Window|AsyncReady|2\n");
            }
        }
        catch { }
    }

    // +0 长度 / +4 序号 / +8 正文。槽尾 +4 版本、+8 已完成、+12 已开始（4 版）。
    private void XamlAsyncRefresh(IntPtr hwnd, int wakeSeq)
    {
        IntPtr shared = _asyncShared;
        if (shared == IntPtr.Zero)
            return;

        int version = _asyncSharedVersion;
        int seq = Marshal.ReadInt32(shared, 4);
        if (version == 4)
        {
            // 迟到的唤醒不能读下一帧，重复的唤醒也不能再次执行同一帧。
            if (wakeSeq != seq || (seq != 0 && Marshal.ReadInt32(shared, AsyncSlotSize + 12) == seq))
                return;
            if (seq > 0)
                Marshal.WriteInt32(shared, AsyncSlotSize + 12, seq);
        }

        try
        {
            int len = Marshal.ReadInt32(shared, 0);
            if (len > 0 && len <= AsyncSlotSize - 8)
            {
                byte[] buf = new byte[len];
                Marshal.Copy(IntPtr.Add(shared, 8), buf, 0, len);
                ProcessMessage(hwnd, Encoding.UTF8.GetString(buf));
            }
        }
        catch (Exception ex)
        {
            LogLine("error", "Engine:Command", "Async update failed, seq=" + seq + ": " + ex);
        }
        finally
        {
            // 完成序号只确认帧已消费（也可能失败）；未知进度的指令不可重放。
            if (seq > 0 && _asyncShared == shared && _asyncSharedVersion == version)
            {
                if (version >= 3 && Marshal.ReadInt32(shared, 4) == seq)
                    Marshal.WriteInt32(shared, AsyncSlotSize + 8, seq);
                XamlAckAsync(seq);
            }
        }
    }

    private void XamlAckAsync(int seq)
    {
        if (seq <= 0)
            return;
        try { SendToAhkAsync("EVENT|" + winId + "|Window|AsyncAck|" + seq.ToString() + "\n"); }
        catch { }
    }

    private void XamlDetachAsync()
    {
        if (_asyncShared == IntPtr.Zero)
            return;
        try { UnmapViewOfFile(_asyncShared); } catch { }
        _asyncShared = IntPtr.Zero;
        _asyncSharedVersion = 0;
    }

    // ---------------------------------------------------------------
    // 宽度：按文本量计算一次，满足需求后不再调整。
    //
    // 不能每帧依赖 SizeToContent 自适应：数值位数变化会同时改变宽高，WPF 每次均须
    // SetWindowPos 重建分层窗口（AllowsTransparency 窗口代价更高）。多窗口并发时
    // 每秒数百次尺寸变更会占满引擎 UI 线程。
    //
    // 现策略：高度交由 SizeToContent(Height)，单行高度恒定；宽度只增不减，
    // 避免数值在 9 与 10 之间反复抖动。
    // ---------------------------------------------------------------
    private void HudUpdateWidth(HudInfo info, string text)
    {
        if (info == null || info.Text == null || win == null)
            return;
        double need = HudMeasureTextWidth(info, text);
        if (need <= 0)
            return;

        // 38 = Border 左右 Padding 14*2 + 边框 1*2 + 余量 8
        double target = Math.Ceiling(need) + 38;
        double cap = info.MaxWidth + 40;
        if (target > cap) target = cap;
        if (target < 80) target = 80;

        double cur = win.Width;
        bool grow = double.IsNaN(cur) || target > cur + 2;
        if (!grow && info.SizeMode)
            return;

        try
        {
            win.SizeToContent = SizeToContent.Height;
            win.Width = grow ? target : cur;
            info.SizeMode = true;
        }
        catch { }
    }

    private double HudMeasureTextWidth(HudInfo info, string text)
    {
        if (text == null || info == null || info.Text == null)
            return 0;
        try
        {
            Typeface tf = new Typeface(info.Text.FontFamily, info.Text.FontStyle,
                info.Text.FontWeight, info.Text.FontStretch);
            double fs = info.Text.FontSize;
            if (double.IsNaN(fs) || fs <= 0)
                fs = 14;

            double max = 0;
            string[] lines = text.Replace("\r", "").Split('\n');
            for (int i = 0; i < lines.Length; i++)
            {
                if (lines[i].Length == 0)
                    continue;
                // 6 参构造自 .NET 4.6.2 起标记为过时（推荐 PixelsPerDip 重载），
                // 但本工程按 .NET 4.0 参考程序集编译，该重载不存在，故沿用 6 参版本；
                // 此处仅测量文本宽度，不使用 PixelsPerDip。
#pragma warning disable 618
                FormattedText ft = new FormattedText(lines[i], CultureInfo.CurrentCulture,
                    FlowDirection.LeftToRight, tf, fs, Brushes.Black);
#pragma warning restore 618
                if (ft.WidthIncludingTrailingWhitespace > max)
                    max = ft.WidthIncludingTrailingWhitespace;
            }
            return max;
        }
        catch { return 0; }
    }

    // ---------------------------------------------------------------
    // 挂接：尺寸交由 WPF（SizeToContent）计算，AHK 不设置宽高
    // ---------------------------------------------------------------
    private HudInfo HudEnsure()
    {
        if (_hud != null)
            return _hud;
        if (win == null)
            return null;

        HudInfo info = new HudInfo();
        info.Text = HudFindText();
        info.Area = win.FindName("DragArea") as FrameworkElement;

        if (info.Text != null)
        {
            try
            {
                info.Text.TextWrapping = TextWrapping.Wrap;
                info.Text.TextTrimming = TextTrimming.None;
                info.Text.TextAlignment = TextAlignment.Left;
                // 首帧即需宽度上限，否则 Wrap 与 SizeToContent 会在无限宽度下量出超宽窗口
                info.Text.MaxWidth = 420;
            }
            catch { }
        }

        try
        {
            // 宽高由内容决定：宽度受 MaxWidth 约束，高度按行数，均由 WPF 测量
            win.Width = double.NaN;
            win.Height = double.NaN;
            win.SizeToContent = SizeToContent.WidthAndHeight;
        }
        catch { }

        win.SizeChanged += delegate(object s, SizeChangedEventArgs e)
        {
            HudInfo cur = _hud;
            if (cur == null)
                return;
            // 尺寸变化后须按新尺寸重算锚点，否则右侧锚定的窗口会随文本变长向右溢出
            if (cur.ReposQueued)
                return;
            cur.ReposQueued = true;
            try
            {
                win.Dispatcher.BeginInvoke(DispatcherPriority.Background, new Action(delegate()
                {
                    cur.ReposQueued = false;
                    // 尚未定位（首帧布局刚完成）时允许回退到整屏，避免停在默认位置
                    HudReposition(cur, !cur.Positioned);
                }));
            }
            catch { cur.ReposQueued = false; }
        };

        win.Closed += delegate
        {
            _hudDragging = false;
            HudStopFollow();
            HudUnhook();
            HudDetachShared(_hud);
            _hud = null;
        };

        _hud = info;
        return info;
    }

    private TextBlock HudFindText()
    {
        try
        {
            TextBlock tb = win.FindName("HudText") as TextBlock;
            if (tb != null)
                return tb;
        }
        catch { }
        try { return BridgeUtil.FindVisualChild<TextBlock>(win); }
        catch { return null; }
    }

    // ---------------------------------------------------------------
    // 跟随：与界面宏 FollowSinglePanel 同一套 —— 定时器每帧「偏差吸收 + 摆位」。
    //
    // 「窗口实际矩形 ≠ 我上次设的坐标」= 有人搬过这个悬浮窗 → 偏差折进偏移。
    // 拖动只是「有人搬过它」的一种：拖动期间让开（由 HudDragTo 逐帧接管），松手那
    // 一帧把落点吸收成偏移，之后照旧跟随。少了这条吸收，松手后下一帧就会按旧偏移
    // 把它写回锚点，表现就是「一拖就弹回默认位置」。
    //
    // 但要扣掉「目标窗口自己动了」这一帧：那一刻悬浮窗还没跟上属于正常，若也吸收，
    // 跟随滞后会被记成偏移，此后每帧都算回同一个错位置。
    // ---------------------------------------------------------------
    private void HudStartFollow()
    {
        HudStopFollow();
        if (_hud == null || win == null || _hud.Mode == 0)
            return;   // 固定坐标模式不跟随
        try
        {
            DispatcherTimer t = new DispatcherTimer(DispatcherPriority.Background, win.Dispatcher);
            t.Interval = TimeSpan.FromMilliseconds(40);
            t.Tick += delegate { HudFollowTick(); };
            _hudTimer = t;
            t.Start();
        }
        catch { _hudTimer = null; }
    }

    private void HudStopFollow()
    {
        if (_hudTimer == null)
            return;
        try { _hudTimer.Stop(); } catch { }
        _hudTimer = null;
    }

    private void HudFollowTick()
    {
        if (_hud == null || win == null)
        {
            HudStopFollow();
            return;
        }
        HudReposition(_hud, false);
    }

    // 定位：锚点对齐 + 偏移，均使用 WPF Left/Top（DIP）
    private void HudReposition(HudInfo info)
    {
        HudReposition(info, false);
    }

    // allowScreenFallback：首次定位时目标窗口可能尚未显示，此时按整屏锚点定位一次，
    // 避免停留在 WPF 默认的 (0,0)。后续跟随不允许回退，保持原位而非跳变。
    private void HudReposition(HudInfo info, bool allowScreenFallback)
    {
        if (info == null || win == null || info.Mode == 0)
            return;

        // 拖动期间窗口由引擎逐帧接管（HudDragTo），定时器让开，避免两边互相写位置。
        // 松手后 _hudDragging 已为 false，HudOnDragEnd 里再用同一条式子把落点吸收成偏移。
        if (_hudDragging)
            return;

        try
        {
            double aw = win.ActualWidth;
            double ah = win.ActualHeight;
            if (double.IsNaN(aw) || aw <= 0)
                aw = win.Width;
            if (double.IsNaN(ah) || ah <= 0)
                ah = win.Height;
            if (double.IsNaN(aw) || double.IsNaN(ah) || aw <= 0 || ah <= 0)
                return;

            double bx, by, bw, bh;
            if (!HudBaseRect(info, allowScreenFallback, out bx, out by, out bw, out bh))
                return;   // 目标窗口不可用（已关闭或最小化）：保持原位

            double ax, ay, fx, fy;
            HudAnchorPoint(info.Anchor, bw, bh, out ax, out ay);
            HudAnchorPoint(info.Anchor, aw, ah, out fx, out fy);
            double baseX = bx + ax - fx;
            double baseY = by + ay - fy;

            double left = win.Left, top = win.Top;
            bool located = !double.IsNaN(left) && !double.IsNaN(top);

            // 目标窗口自己移动的那一帧不吸收，否则跟随滞后会被误记成偏移
            bool winMoved = info.HasLastWin
                && (Math.Abs(bx - info.LastWinX) > 0.5 || Math.Abs(by - info.LastWinY) > 0.5);
            if (located && info.Positioned && !winMoved
                && (Math.Abs(left - info.LastLeft) > 3 || Math.Abs(top - info.LastTop) > 3))
            {
                info.OffX = Math.Round(left - baseX);
                info.OffY = Math.Round(top - baseY);
            }

            double nx = Math.Round(baseX + info.OffX);
            double ny = Math.Round(baseY + info.OffY);

            // 窗口未定位时 Left/Top 为 NaN，与任何值比较均为 false，须单独判断
            if (!located || Math.Abs(nx - left) > 0.4)
                win.Left = nx;
            if (!located || Math.Abs(ny - top) > 0.4)
                win.Top = ny;

            info.LastLeft = nx;
            info.LastTop = ny;
            info.LastWinX = bx;
            info.LastWinY = by;
            info.HasLastWin = true;
            info.Positioned = true;
        }
        catch { }
    }

    // 锚点基准区域：跟随窗口时取目标窗口可见边框，否则取整个虚拟桌面
    private bool HudBaseRect(HudInfo info, bool allowFallback, out double bx, out double by, out double bw, out double bh)
    {
        bx = SystemParameters.VirtualScreenLeft;
        by = SystemParameters.VirtualScreenTop;
        bw = SystemParameters.VirtualScreenWidth;
        bh = SystemParameters.VirtualScreenHeight;

        if (info.Mode != 2 || info.Target == IntPtr.Zero)
            return true;

        try
        {
            if (!HudWindowVisible(info.Target))
                return allowFallback;
            Matrix m = HudDeviceToDip();
            RECT r;
            if (!HudTryGetVisibleRect(info.Target, out r))
                return allowFallback;
            Point tl = m.Transform(new Point(r.left, r.top));
            Point br = m.Transform(new Point(r.right, r.bottom));
            double w = br.X - tl.X;
            double h = br.Y - tl.Y;
            if (w <= 0 || h <= 0)
                return allowFallback;
            bx = tl.X;
            by = tl.Y;
            bw = w;
            bh = h;
            return true;
        }
        catch { return allowFallback; }
    }

    private bool HudWindowVisible(IntPtr hwnd)
    {
        try
        {
            if (!IsWindow(hwnd) || !IsWindowVisible(hwnd) || HudIsIconic(hwnd))
                return false;
        }
        catch { return false; }
        return true;
    }

    private bool HudTryGetVisibleRect(IntPtr hwnd, out RECT rect)
    {
        rect = new RECT();
        try
        {
            RECT dwm;
            if (HudDwmGetWindowAttribute(hwnd, 9, out dwm, Marshal.SizeOf(typeof(RECT))) == 0)
            {
                if (dwm.right > dwm.left && dwm.bottom > dwm.top)
                {
                    rect = dwm;
                    return true;
                }
            }
        }
        catch { }
        try { return GetWindowRect(hwnd, out rect); }
        catch { return false; }
    }

    private Matrix HudDeviceToDip()
    {
        try
        {
            PresentationSource src = PresentationSource.FromVisual(win);
            if (src != null && src.CompositionTarget != null)
                return src.CompositionTarget.TransformFromDevice;
        }
        catch { }
        return Matrix.Identity;
    }

    private static void HudAnchorPoint(int anchor, double w, double h, out double x, out double y)
    {
        int col = 2, row = 0;
        switch (anchor)
        {
            case 0: col = 0; row = 0; break;
            case 1: col = 0; row = 1; break;
            case 2: col = 0; row = 2; break;
            case 3: col = 1; row = 0; break;
            case 4: col = 1; row = 1; break;
            case 5: col = 1; row = 2; break;
            case 6: col = 2; row = 0; break;
            case 7: col = 2; row = 1; break;
            default: col = 2; row = 2; break;
        }
        x = (col == 0) ? 0 : (col == 1 ? w / 2.0 : w);
        y = (row == 0) ? 0 : (row == 1 ? h / 2.0 : h);
    }

    // ---------------------------------------------------------------
    // 跟随目标窗口：监听 WinEvent 位置变化，事件驱动，不使用定时器
    // ---------------------------------------------------------------
    private void HudHook(HudInfo info)
    {
        HudUnhook();
        if (info == null || info.Mode != 2 || info.Target == IntPtr.Zero)
            return;
        try
        {
            _hudHookProc = new HudHookProc(HudOnWinEvent);
            // flags=0 即 WINEVENT_OUTOFCONTEXT：回调投递到安装线程的消息循环（UI 线程）
            _hudHook = SetWinEventHook(HUD_EVENT_LOCATIONCHANGE, HUD_EVENT_LOCATIONCHANGE,
                IntPtr.Zero, _hudHookProc, 0, 0, 0);
        }
        catch
        {
            _hudHook = IntPtr.Zero;
            _hudHookProc = null;
        }
    }

    private void HudUnhook()
    {
        try
        {
            if (_hudHook != IntPtr.Zero)
                UnhookWinEvent(_hudHook);
        }
        catch { }
        _hudHook = IntPtr.Zero;
        _hudHookProc = null;
    }

    private void HudOnWinEvent(IntPtr hook, uint eventType, IntPtr hwnd, int idObject, int idChild,
        uint dwEventThread, uint dwmsEventTime)
    {
        HudInfo info = _hud;
        if (info == null || hwnd != info.Target)
            return;
        // 仅关注顶层窗口自身的位置变化，忽略子控件事件
        if (idObject != 0 || idChild != 0)
            return;
        if (info.ReposQueued)
            return;
        info.ReposQueued = true;
        try
        {
            win.Dispatcher.BeginInvoke(DispatcherPriority.Background, new Action(delegate()
            {
                info.ReposQueued = false;
                HudReposition(info);
            }));
        }
        catch { info.ReposQueued = false; }
    }

    // ---------------------------------------------------------------
    // 拖动：自行跟随鼠标，不使用 DragMove()
    //
    // DragMove 依赖 WM_NCLBUTTONDOWN/HTCAPTION 的系统拖动循环，对
    // WS_EX_NOACTIVATE 的透明无边框窗口不保证生效。此处采用鼠标捕获加屏幕坐标
    // 增量计算，事件驱动，不引入定时器。
    // ---------------------------------------------------------------
    private bool _hudDragging;
    private double _hudDragCursorX, _hudDragCursorY;
    private double _hudDragLeft, _hudDragTop;

    internal void HudBeginDrag(UIElement area)
    {
        if (_hud == null || win == null || area == null)
            return;
        double cx, cy;
        if (!HudCursorPos(out cx, out cy))
            return;
        try
        {
            _hudDragging = true;
            _hudDragCursorX = cx;
            _hudDragCursorY = cy;
            _hudDragLeft = double.IsNaN(win.Left) ? 0 : win.Left;
            _hudDragTop = double.IsNaN(win.Top) ? 0 : win.Top;
            area.CaptureMouse();
        }
        catch
        {
            _hudDragging = false;
        }
    }

    internal void HudDragTo()
    {
        if (!_hudDragging || _hud == null || win == null)
            return;
        double cx, cy;
        if (!HudCursorPos(out cx, out cy))
            return;
        try
        {
            win.Left = Math.Round(_hudDragLeft + (cx - _hudDragCursorX));
            win.Top = Math.Round(_hudDragTop + (cy - _hudDragCursorY));
        }
        catch { }
    }

    internal void HudEndDrag(UIElement area)
    {
        if (!_hudDragging)
            return;
        _hudDragging = false;
        try
        {
            if (area != null)
                area.ReleaseMouseCapture();
        }
        catch { }
        HudOnDragEnd();
    }

    // 鼠标屏幕坐标（DIP）：GetCursorPos 返回物理像素，按本窗口 DPI 换算
    private bool HudCursorPos(out double x, out double y)
    {
        x = 0;
        y = 0;
        try
        {
            POINT pt;
            if (!GetCursorPos(out pt))
                return false;
            Point p = HudDeviceToDip().Transform(new Point(pt.x, pt.y));
            x = p.X;
            y = p.Y;
            return true;
        }
        catch { return false; }
    }

    // ---------------------------------------------------------------
    // 拖动结束：只负责回传持久化值。落点由这一帧的「偏差吸收」折算成偏移
    // （与界面宏 FollowSinglePanel 同一条式子），定位不额外参与拖动计算。
    // ---------------------------------------------------------------
    private void HudOnDragEnd()
    {
        HudInfo info = _hud;
        if (info == null || win == null)
            return;
        try
        {
            double l = win.Left, t = win.Top;
            if (double.IsNaN(l) || double.IsNaN(t))
                return;
            string payload;
            if (info.Mode == 0)
            {
                info.UserMoved = true;
                info.LastLeft = l;
                info.LastTop = t;
                payload = ((long)Math.Round(l)).ToString(CultureInfo.InvariantCulture)
                    + "," + ((long)Math.Round(t)).ToString(CultureInfo.InvariantCulture);
            }
            else
            {
                // 松手可能落在两次 tick 之间，补一次吸收
                HudReposition(info, false);
                // 取不到基准矩形（目标已关闭/最小化）时偏移没吸收，别把错值写回去
                if (Math.Abs(info.LastLeft - l) > 2 || Math.Abs(info.LastTop - t) > 2)
                    return;
                payload = ((long)Math.Round(info.OffX)).ToString(CultureInfo.InvariantCulture)
                    + "," + ((long)Math.Round(info.OffY)).ToString(CultureInfo.InvariantCulture);
            }
            SendToAhkAsync("EVENT|" + winId + "|Window|HudMoved|" + BridgeUtil.LengthPrefix(payload) + "\n");
        }
        catch { }
    }
}
