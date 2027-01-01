using System.Text.RegularExpressions;
// =============================================================================
// Engine lifecycle & host: Main, RunEngine, window events, state fields
// =============================================================================
using System;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Interop;
using System.Runtime.InteropServices;
using System.Text;
using System.Xml;
using System.Reflection;
using System.Windows.Documents;
using System.Windows.Media;
using System.Windows.Markup;
using Color = System.Windows.Media.Color;

#if ENABLE_WEBVIEW
using Microsoft.Web.WebView2.Wpf;
using Microsoft.Web.WebView2.Core;
#endif
public partial class AhkWpfEngine
{
    string winId; HostSender senderQueue; string[] tracked; Window win;
    RmtFirstFrame firstFrame;
    bool waitForInitialUpdates;
    // XAML 里写的 WindowChrome.CaptionHeight（设计尺寸）。窗口标题栏热区是窗口 DIP，不随界面
    // 缩放变化，必须按当前缩放比换算，否则字号放大后热区会压到标题栏下方的控件上。
    double _chromeCaptionDesign = -1;
    // 系统阴影补丁的尺寸签名。拖动时位置在变、尺寸不变，签名相同就不再打 DWM。
    string _systemShadowSig;
    bool _systemShadowPosted;
    // SizeChanged/LocationChanged 尾触发防抖：停稳后再 UpdateSnapState，避免最大化动画连打卡死。
    System.Windows.Threading.DispatcherTimer _snapStateTimer;
    bool _snapStateNeedChrome;
    System.Collections.Generic.HashSet<string> _boundEvents = new System.Collections.Generic.HashSet<string>();
    System.Collections.Generic.Dictionary<string, object> _boundEventCtrls = new System.Collections.Generic.Dictionary<string, object>();
    System.Collections.Generic.Dictionary<string, object> _controlCache = new System.Collections.Generic.Dictionary<string, object>();
    bool LightweightEvents = false; // When true, events only send the triggering control's value (use ui.Query() for others)
    System.Collections.Generic.Dictionary<string, string> canvasModes = new System.Collections.Generic.Dictionary<string, string>();
    // 画布本地坐标下的最近光标位置（PreviewMouseMove 更新；供粘贴锚点 / CanvasMouseLive 查询）
    System.Collections.Generic.Dictionary<string, Point> canvasMouseCache = new System.Collections.Generic.Dictionary<string, Point>();
    System.Windows.Shapes.Rectangle selectionBox = null;
    Point selectionStart;
    // 右键点的屏幕设备坐标（右键松开时由 PointToScreen 换算），仅用于诊断日志：与菜单实际左上角对比偏移。
    static double _ctxMenuClickDevX = 0;
    static double _ctxMenuClickDevY = 0;

    [DllImport("kernel32.dll")]
    private static extern uint WaitForSingleObject(IntPtr handle, uint milliseconds);

    private static void WaitForAhkHost(int pid)
    {
        try
        {
            using (var host = System.Diagnostics.Process.GetProcessById(pid))
                host.WaitForExit();
        }
        catch (ArgumentException)
        {
            // 部分环境中进程枚举漏掉仍在运行的 AHK，直接请求同步句柄确认其生命周期。
            const uint synchronize = 0x00100000;
            IntPtr handle = OpenProcess(synchronize, false, pid);
            if (handle == IntPtr.Zero) return;
            try { WaitForSingleObject(handle, uint.MaxValue); }
            finally { CloseHandle(handle); }
        }
    }

    // ---- 异步建窗通道 ----
    // 建窗 XAML 常达数十 KB，只能通过 WM_COPYDATA 传输，而该消息仅支持 SendMessage：
    // AHK 须等待 daemon 从队列取出后才返回。daemon 为单线程，渲染其他窗口时该等待
    // 为数十至数百毫秒，期间 AHK 主线程完全阻塞，悬浮窗刷新定时器随之停滞。
    //
    // 改为「AHK 写共享内存 + PostMessage」：投递即返回，payload 在 WndProc 中同步拷出，
    // 建窗仍交由 Dispatcher 异步执行，AHK 侧不再有同步等待。
    private static uint _wmCreateAsync = 0;

    private static uint WmCreateAsync
    {
        get
        {
            if (_wmCreateAsync == 0)
                _wmCreateAsync = RegisterWindowMessageW("RMT_XAML_CREATE");
            return _wmCreateAsync;
        }
    }

    // 从消息携带的原子读取映射名，取出完整 payload。
    // 必须在 WndProc 中同步读完：AHK 侧随后可能复用同一映射发送下一条。
    private static string ReadCreatePayload(ushort atom)
    {
        if (atom == 0)
            return null;
        StringBuilder sb = new StringBuilder(512);
        uint n = GlobalGetAtomNameW(atom, sb, sb.Capacity);
        // 原子为引用计数：AHK 添加一次，此处用毕删除一次，双方无需额外回收
        try { GlobalDeleteAtom(atom); } catch { }
        if (n == 0)
            return null;
        string name = sb.ToString();
        IntPtr h = OpenFileMappingW(HUD_FILE_MAP_READ, false, name);
        if (h == IntPtr.Zero)
            return null;
        try
        {
            IntPtr p = MapViewOfFile(h, HUD_FILE_MAP_READ, 0, 0, UIntPtr.Zero);
            if (p == IntPtr.Zero)
                return null;
            try
            {
                int len = Marshal.ReadInt32(p, 0);
                if (len <= 0 || len > 64 * 1024 * 1024)
                    return null;
                byte[] bytes = new byte[len];
                Marshal.Copy(new IntPtr(p.ToInt64() + 4), bytes, 0, len);
                return Encoding.UTF8.GetString(bytes);
            }
            finally { UnmapViewOfFile(p); }
        }
        finally { CloseHandle(h); }
    }

    [STAThread]
    public static void Main(string[] args)
    {
        EnableDpiAwareness();
        AppDomain.CurrentDomain.AssemblyResolve += (sender, resolveArgs) =>
        {
            string name = new AssemblyName(resolveArgs.Name).Name;
            foreach (var a in AppDomain.CurrentDomain.GetAssemblies())
            {
                if (a.GetName().Name.Equals(name, StringComparison.OrdinalIgnoreCase))
                {
                    return a;
                }
            }
            string resourceName = name + ".dll";
            var asm = Assembly.GetExecutingAssembly();
            string matchName = null;
            foreach (var r in asm.GetManifestResourceNames())
            {
                if (r.EndsWith(resourceName, StringComparison.OrdinalIgnoreCase))
                {
                    matchName = r;
                    break;
                }
            }
            if (matchName != null)
            {
                using (var stream = asm.GetManifestResourceStream(matchName))
                {
                    if (stream != null)
                    {
                        byte[] data = new byte[stream.Length];
                        stream.Read(data, 0, data.Length);
                        return Assembly.Load(data);
                    }
                }
            }
            try
            {
                string tempPath = GetCacheDir();
                string localDllPath = System.IO.Path.Combine(tempPath, resourceName);
                if (System.IO.File.Exists(localDllPath))
                {
                    return System.Reflection.Assembly.LoadFrom(localDllPath);
                }
                string exeDir = System.IO.Path.GetDirectoryName(Assembly.GetExecutingAssembly().Location);
                if (!string.IsNullOrEmpty(exeDir))
                {
                    string altPath = System.IO.Path.Combine(exeDir, resourceName);
                    if (System.IO.File.Exists(altPath))
                    {
                        return System.Reflection.Assembly.LoadFrom(altPath);
                    }
                }
            }
            catch { }
            return null;
        };

        try
        {
            EventManager.RegisterClassHandler(typeof(Slider), Slider.PreviewMouseLeftButtonDownEvent, new System.Windows.Input.MouseButtonEventHandler(Slider_PreviewMouseLeftButtonDown), true);
            if (args.Length >= 3 && args[0] == "--daemon")
            {
                if (args.Contains("--no-log"))
                {
                    EnableLogging = false;
                }
                try
                {
                    if (EnableLogging)
                    {
                        //try { System.IO.File.AppendAllText(@"C:\projects\ahk\ahk-xaml\daemon_log.txt", "Daemon started with args: " + string.Join(" ", args) + "\n"); } catch { }
                    }
                    int ahkPid = int.Parse(args[1]);
                    IntPtr ahkHwnd = (IntPtr)long.Parse(args[2]);

                    // 隐藏接收窗口创建期间只预编译公共建窗入口，不在后台线程创建 WPF 控件。
                    if (Environment.ProcessorCount > 1)
                        System.Threading.ThreadPool.QueueUserWorkItem(delegate {
                            PrepareEntryPoints(typeof(AhkWpfEngine),"ProcessSingleMessage","RunEngineInline","BindEvent","ProcessMessage","ShowEngineWindow");
                        });
                    HwndSourceParameters parameters = new HwndSourceParameters("DaemonReceiver", 0, 0);
                    parameters.WindowStyle = 0;
                    HwndSource msgWindow = new HwndSource(parameters);

                    // 建窗派发：同步（COPYDATA）与异步（共享内存 + PostMessage）入口共用。
                    // 仅执行解析与 BeginInvoke，实际建窗仍在 Dispatcher 上异步执行。
                    Action<string> dispatchCreate = delegate(string text)
                    {
                        if (text.StartsWith("CREATE_WINDOW_INLINE|"))
                        {
                            // 内联模式：XAML 与事件表直接嵌入消息
                            // 格式：CREATE_WINDOW_INLINE|winId|trackedCsv|scriptName|ownerHwnd|xaml\n---AHK-XAML-EVENTS---\nevents
                            string[] p = text.Split(new[] { '|' }, 6);
                            if (p.Length >= 6)
                            {
                                string wId = p[1];
                                string tCsv = p[2];
                                string sName = p[3];
                                string oHwnd = p[4];
                                string inlineData = p[5];

                                System.Windows.Threading.Dispatcher.CurrentDispatcher.BeginInvoke(new Action(() =>
                                {
                                    try
                                    {
                                        AhkWpfEngine eng = new AhkWpfEngine();
                                        eng.RunEngineInline(wId, ahkHwnd.ToString(), tCsv, sName, oHwnd, inlineData, true);
                                    }
                                    catch (Exception ex)
                                    {
                                        byte[] b = Encoding.UTF8.GetBytes("EVENT|" + wId + "|Engine|Error|" + BridgeUtil.LengthPrefix(ex.ToString()) + "\n");
                                        var c = new COPYDATASTRUCT { cbData = b.Length + 1, lpData = Marshal.AllocHGlobal(b.Length + 1) };
                                        Marshal.Copy(b, 0, c.lpData, b.Length); Marshal.WriteByte(c.lpData, b.Length, 0);
                                        SendMessage(ahkHwnd, 0x004A, IntPtr.Zero, ref c);
                                        Marshal.FreeHGlobal(c.lpData);
                                    }
                                }));
                            }
                        }
                        else if (text.StartsWith("CREATE_WINDOW|"))
                        {
                            string[] p = text.Split(new[] { '|' }, 9);
                            if (p.Length >= 7)
                            {
                                string wId = p[1];
                                string tCsv = p[2];
                                string sName = p[3];
                                string oHwnd = p[4];
                                string xPath = p[5];
                                string ePath = p[6];
                                double parsedScale;
                                bool parsedSkip;
                                double? initialScale = p.Length > 7 && double.TryParse(p[7], System.Globalization.NumberStyles.Float,
                                    System.Globalization.CultureInfo.InvariantCulture, out parsedScale) && IsUiScalePreset(parsedScale)
                                    ? (double?)parsedScale : null;
                                bool? skipScale = p.Length > 8 && bool.TryParse(p[8], out parsedSkip) ? (bool?)parsedSkip : null;

                                System.Windows.Threading.Dispatcher.CurrentDispatcher.BeginInvoke(new Action(() =>
                                {
                                    try
                                    {
                                        AhkWpfEngine eng = new AhkWpfEngine();
                                        eng.RunEngine(wId, ahkHwnd.ToString(), tCsv, sName, xPath, ePath, oHwnd, true, initialScale, skipScale);
                                    }
                                    catch (Exception ex)
                                    {
                                        byte[] b = Encoding.UTF8.GetBytes("EVENT|" + wId + "|Engine|Error|" + BridgeUtil.LengthPrefix(ex.ToString()) + "\n");
                                        var c = new COPYDATASTRUCT { cbData = b.Length + 1, lpData = Marshal.AllocHGlobal(b.Length + 1) };
                                        Marshal.Copy(b, 0, c.lpData, b.Length); Marshal.WriteByte(c.lpData, b.Length, 0);
                                        SendMessage(ahkHwnd, 0x004A, IntPtr.Zero, ref c);
                                        Marshal.FreeHGlobal(c.lpData);
                                    }
                                }));
                            }
                        }
                    };

                    msgWindow.AddHook((IntPtr hwnd, int msg, IntPtr wParam, IntPtr lParam, ref bool handled) =>
                    {
                        if (msg == 0x004A)
                        {
                            try
                            {
                                var cds = (COPYDATASTRUCT)Marshal.PtrToStructure(lParam, typeof(COPYDATASTRUCT));
                                byte[] bytes = new byte[cds.cbData];
                                Marshal.Copy(cds.lpData, bytes, 0, cds.cbData);
                                dispatchCreate(Encoding.UTF8.GetString(bytes).TrimEnd('\0'));
                            }
                            catch { }
                            handled = true;
                        }
                        else if (msg == (int)WmCreateAsync)
                        {
                            // 异步建窗：payload 存于共享内存，读取后立即返回，不等待建窗完成
                            try
                            {
                                string text = ReadCreatePayload((ushort)(wParam.ToInt64() & 0xFFFF));
                                if (text != null)
                                    dispatchCreate(text);
                            }
                            catch { }
                            handled = true;
                        }
                        return IntPtr.Zero;
                    });

                    System.Threading.Thread t = new System.Threading.Thread(() =>
                    {
                        try
                        {
                            WaitForAhkHost(ahkPid);
                            Environment.Exit(0);
                        }
                        catch { Environment.Exit(0); }
                    });
                    t.IsBackground = true;
                    t.Start();

                    Application app = new Application();
                    app.ShutdownMode = ShutdownMode.OnExplicitShutdown;
                    // 诊断：记下未处理异常栈，便于定位「双击对话 RTB 主窗消失」根因。
                    app.DispatcherUnhandledException += (s, e) =>
                    {
                        try
                        {
                            string path = System.IO.Path.Combine(GetBuildDir(), "dispatcher_unhandled.log");
                            System.IO.File.AppendAllText(path,
                                DateTime.Now.ToString("s") + "\r\n" + e.Exception + "\r\n\r\n");
                            LogLine("error", "Engine:Host", "DispatcherUnhandled: " + e.Exception.GetType().FullName + ": " + e.Exception.Message);
                        }
                        catch { }
                    };
                    AppDomain.CurrentDomain.UnhandledException += (s, e) =>
                    {
                        try
                        {
                            string path = System.IO.Path.Combine(GetBuildDir(), "domain_unhandled.log");
                            System.IO.File.AppendAllText(path,
                                DateTime.Now.ToString("s") + "\r\n" + e.ExceptionObject + "\r\n\r\n");
                        }
                        catch { }
                    };

                    try
                    {
                        LoadComponentStyles(app);
                    }
                    catch (Exception ex)
                    {
                        try
                        {
                            System.IO.File.AppendAllText(System.IO.Path.Combine(GetBuildDir(), "daemon_error.txt"), "Error loading components: " + ex.ToString() + "\n");
                        }
                        catch { }
                        LogLine("error", "Engine:Host", "Error loading components: " + ex.Message + " (dump: daemon_error.txt)");
                    }

                    // 预热窗口实验结论（2026-11，实测主窗可见时间，其余条件相同）：
                    //   原版 dummy（0x0 + Button/TextBox/CheckBox/ListBox/TreeView，Show 后立即 Hide）  859ms
                    //   轻量版（0x0 + 中文 TextBlock，等一帧再 Hide）                                 715ms
                    //   完全不预热                                                                    638ms  ← 最优
                    // 原因：预热窗口在 daemon 的 Ready 路径上是同步执行的（~78ms），换来的渲染/字形
                    // 收益远小于这笔开销；而主窗自己首次渲染时，渲染线程本来就和 UI 线程并行。
                    // 所以这里不再预热，保留说明避免以后重复踩坑。
                    // try
                    // {
                    //     var warm = new Window { Width = 0, Height = 0, WindowStyle = WindowStyle.None,
                    //         ShowInTaskbar = false, ShowActivated = false, ResizeMode = ResizeMode.NoResize,
                    //         Left = -10000, Top = -10000 };
                    //     warm.Content = new TextBlock { Text = "正在加载配置 中文预热点 ABCDEFGHIJ 0123456789" };
                    //     warm.Show();
                    //     app.Dispatcher.BeginInvoke(new Action(() => { try { warm.Hide(); } catch { } }),
                    //         System.Windows.Threading.DispatcherPriority.Background);
                    // }
                    // catch { }
#if ENABLE_WEBVIEW
                    try {
                        var wv = new Microsoft.Web.WebView2.Wpf.WebView2();
                        string customDir = Environment.GetEnvironmentVariable("AHK_XAML_WEBVIEW_DIR");
                        string wvDataDir = !string.IsNullOrEmpty(customDir) ? customDir : System.IO.Path.Combine(GetLogDir(), "WebView2Data");
                        wv.CreationProperties = new Microsoft.Web.WebView2.Wpf.CoreWebView2CreationProperties {
                            UserDataFolder = wvDataDir
                        };
                    } catch { }
#endif
                    // 样式和预热都结束后再报 Ready。提前报的话，AHK 会在 UI 线程还堵在
                    // LoadComponentStyles 时送来 CREATE_WINDOW，超时后引擎被杀掉，主窗口永远不出现。
                    app.Dispatcher.BeginInvoke(new Action(() =>
                    {
                        try
                        {
                            byte[] rBytes = Encoding.UTF8.GetBytes("DAEMON|Ready|" + msgWindow.Handle.ToString() + "\n");
                            var rCds = new COPYDATASTRUCT { cbData = rBytes.Length + 1, lpData = Marshal.AllocHGlobal(rBytes.Length + 1) };
                            Marshal.Copy(rBytes, 0, rCds.lpData, rBytes.Length);
                            Marshal.WriteByte(rCds.lpData, rBytes.Length, 0);
                            SendMessage(ahkHwnd, 0x004A, IntPtr.Zero, ref rCds);
                            Marshal.FreeHGlobal(rCds.lpData);
                        }
                        catch { }
                    }));

                    app.Run();
                }
                catch { }
                return;
            }
            if (args.Length >= 2 && args[0] == "--prewarm")
            {
                try
                {
                    int pid = int.Parse(args[1]);
                    var dummy = new Window { Width = 0, Height = 0, WindowStyle = WindowStyle.None, ShowInTaskbar = false, AllowsTransparency = true, Opacity = 0 };
                    dummy.Show();
                    dummy.Hide();
#if ENABLE_WEBVIEW
                    try {
                        var wv = new Microsoft.Web.WebView2.Wpf.WebView2();
                        string customDir = Environment.GetEnvironmentVariable("AHK_XAML_WEBVIEW_DIR");
                        string wvDataDir = !string.IsNullOrEmpty(customDir) ? customDir : System.IO.Path.Combine(GetLogDir(), "WebView2Data");
                        wv.CreationProperties = new Microsoft.Web.WebView2.Wpf.CoreWebView2CreationProperties {
                            UserDataFolder = wvDataDir
                        };
                    } catch { }
#endif
                    System.Threading.Thread t = new System.Threading.Thread(() =>
                    {
                        try
                        {
                            var p = System.Diagnostics.Process.GetProcessById(pid);
                            p.WaitForExit();
                            Environment.Exit(0);
                        }
                        catch { Environment.Exit(0); }
                    });
                    t.IsBackground = true;
                    t.Start();
                    new Application().Run();
                }
                catch { }
                return;
            }
            if (args.Length >= 3 && args[0] == "--compress")
            {
                try
                {
                    byte[] data = System.IO.File.ReadAllBytes(args[1]);
                    using (var fs = new System.IO.FileStream(args[2], System.IO.FileMode.Create))
                    using (var gz = new System.IO.Compression.GZipStream(fs, System.IO.Compression.CompressionMode.Compress))
                    {
                        gz.Write(data, 0, data.Length);
                    }
                }
                catch (Exception ex) { Console.WriteLine(ex); }
                return;
            }
            if (args.Length < 3) return;
            AhkWpfEngine engine = new AhkWpfEngine();
            if (args.Length >= 5)
            {
                int ahkPid = int.Parse(args[3]);
                string scriptName = args[4];
                System.Threading.Thread t = new System.Threading.Thread(() =>
                {
                    try
                    {
                        System.Diagnostics.Process p = System.Diagnostics.Process.GetProcessById(ahkPid);
                        p.WaitForExit();
                        Application.Current.Dispatcher.Invoke(() =>
                        {
                            try
                            {
                                string state = engine.CollectState();
                                string dumpFile = "AhkWpf_StateDump_" + scriptName + ".ini";
                                System.IO.File.WriteAllText(System.IO.Path.Combine(GetBuildDir(), dumpFile), state);
                                LogLine("debug", "Engine:Host", "State dump written: " + dumpFile);
                            }
                            catch { }
                            Environment.Exit(0);
                        });
                    }
                    catch { Environment.Exit(0); }
                });
                t.IsBackground = true;
                t.Start();
            }
            engine.RunEngine(args[0], args[1], args[2], args.Length >= 5 ? args[4] : "", args.Length >= 6 ? args[5] : "", args.Length >= 7 ? args[6] : "", args.Length >= 8 ? args[7] : "0", false);
        }
        catch (Exception ex)
        {
            try
            {
                if (EnableLogging) System.IO.File.WriteAllText(System.IO.Path.Combine(GetBuildDir(), "AhkWpfError.log"), ex.ToString());
            }
            catch { }
            LogLine("error", "Engine:Host", "Engine main failed: " + ex.Message + " (dump: AhkWpfError.log)");
            Environment.Exit(1);
        }
    }

    // 首帧使用最终主题色。只允许颜色和标识符进入 XAML，保留同名的非画刷资源。
    private static string ApplyInitialBrushes(string data, out CornerRadius radius)
    {
        radius = new CornerRadius(12);
        if (!data.StartsWith("#BRUSH#", StringComparison.Ordinal)) return data;
        int end = data.IndexOf(':', 7);
        int length;
        if (end < 0 || !int.TryParse(data.Substring(7, end - 7), out length)
            || length < 0 || length > data.Length - end - 1)
            throw new FormatException("Invalid initial brush payload");
        var colors = new System.Collections.Generic.Dictionary<string, string>(StringComparer.Ordinal);
        foreach (string pair in data.Substring(end + 1, length).Split(';'))
        {
            const string prefix = "WindowRadius=CornerRadius:";
            if (pair.StartsWith(prefix, StringComparison.Ordinal))
            {
                // 首次贴靠检测直接使用主题圆角，避免加载后再改变 WindowChrome。
                try { radius = (CornerRadius)new CornerRadiusConverter().ConvertFromString(pair.Substring(prefix.Length)); }
                catch { } // 无效值沿用默认圆角
                continue;
            }
            if (!Regex.IsMatch(pair, @"\A\w+=#[0-9A-Fa-f]{6}([0-9A-Fa-f]{2})?\z")) continue;
            int eq = pair.IndexOf('=');
            string key = pair.Substring(0, eq);
            colors[key] = "<SolidColorBrush x:Key=\"" + key + "\" Color=\"" + pair.Substring(eq + 1) + "\" />";
        }
        string xaml = data.Substring(end + 1 + length);
        if (colors.Count == 0) return xaml;
        var missing = new System.Collections.Generic.HashSet<string>(colors.Keys);
        xaml = Regex.Replace(xaml, @"<SolidColorBrush\b[^>]*\bx:Key=""(\w+)""[^>]*/>|x:Key=""(\w+)""", m =>
        {
            bool brush = m.Groups[1].Success;
            string key = m.Groups[brush ? 1 : 2].Value;
            missing.Remove(key);
            string value;
            return brush && colors.TryGetValue(key, out value) ? value : m.Value;
        });
        if (missing.Count == 0) return xaml;
        var extra = new StringBuilder();
        foreach (string key in missing) extra.Append(colors[key]);
        return xaml.Replace("</Window.Resources>", extra.ToString() + "</Window.Resources>");
    }

    static void PrepareEntryPoints(Type type,params string[] names)
    {
        // 仅优化首次 JIT。方法改名或运行时不支持预编译时，仍走正常的按需编译。
        const BindingFlags flags=BindingFlags.DeclaredOnly|BindingFlags.Instance|BindingFlags.Static|BindingFlags.Public|BindingFlags.NonPublic;
        try {
            foreach(var method in type.GetMethods(flags))
                if(Array.IndexOf(names,method.Name)>=0 && !method.ContainsGenericParameters)
                    System.Runtime.CompilerServices.RuntimeHelpers.PrepareMethod(method.MethodHandle);
            if(type!=typeof(AhkWpfEngine))
                foreach(var ctor in type.GetConstructors(flags & ~BindingFlags.Static))
                    System.Runtime.CompilerServices.RuntimeHelpers.PrepareMethod(ctor.MethodHandle);
        } catch (Exception) { }
    }

    public void RunEngineInline(string id, string hwndStr, string trackedCsv, string scriptName, string ownerHwndStr, string inlineData, bool isDaemon)
    {
        // 后台启动标记：AHK 在 inline 数据前加 #HIDDEN#，窗口建好后立刻收起（rmt -min）
        bool startHidden = false;
        if (inlineData.StartsWith("#HIDDEN#", StringComparison.Ordinal))
        {
            startHidden = true;
            inlineData = inlineData.Substring(8);
        }
        waitForInitialUpdates = inlineData.StartsWith("#INIT#", StringComparison.Ordinal);
        if (waitForInitialUpdates) inlineData = inlineData.Substring(6);
        // Fast path: parse XAML + events directly from the inline data
        string[] parts = inlineData.Split(new[] { "\n---AHK-XAML-EVENTS---\n" }, 2, StringSplitOptions.None);
        CornerRadius initialRadius;
        string xamlContent = ApplyInitialBrushes(parts[0], out initialRadius);
        string eventsContent = parts.Length > 1 ? parts[1] : "";

        winId = id; senderQueue = new HostSender((IntPtr)long.Parse(hwndStr));
        lock (_activeEngines)
        {
            _activeEngines[winId] = this;
        }
        // 把日志投递接到宿主通道：引擎只发消息，不写文件（落盘由 AHK 日志中心负责）。
        if (LogSink == null)
        {
            // 日志通道跨窗口存活，只保留发送队列，避免持有首个窗口和控件树。
            LogSink = senderQueue.Post;
            // 兜底刷子：不足一批的日志每秒投递一次，避免尾部记录压在队列里
            var logTimer = new System.Windows.Threading.DispatcherTimer { Interval = TimeSpan.FromSeconds(1) };
            logTimer.Tick += (sender, args) => { try { AhkWpfEngine.FlushLogQueue(); } catch { } };
            logTimer.Start();
        }
        tracked = trackedCsv.Split(new[] { ',' }, StringSplitOptions.RemoveEmptyEntries);

#if ENABLE_WEBVIEW
        PreprocessXamlAndExtractWebViewSources(ref xamlContent);
#endif
        byte[] xamlBytes = Encoding.UTF8.GetBytes(xamlContent);
        // 只有 XAML 里真的带 WebView2 控件才需要遍历整棵树去配它。
        // 主窗口这种上千控件的大窗口，这一趟遍历实测要 700ms+，找不到就白烧。
        bool hasWebView2 = xamlContent.IndexOf("WebView2", StringComparison.OrdinalIgnoreCase) >= 0;
        if (Application.Current == null) new Application();
        try
        {
            using (var stream = new System.IO.MemoryStream(xamlBytes))
            {
                win = (Window)XamlReader.Load(stream);
            }
            SyncWindowResourcesToApp(win);
            xamlContent = null;
            xamlBytes = null;

            // 界面缩放、资源换算与首帧计时都在 PrepareWindowUiScale 里，
            // 位于 owner 赋值之后、第一次 Show 之前。
        }
        catch (XamlParseException ex)
        {
            string[] xamlLines = Encoding.UTF8.GetString(xamlBytes).Replace("\r\n", "\n").Split('\n');
            string snippet = "Unknown";
            string ahkLine = "Unknown";
            if (ex.LineNumber > 0 && ex.LineNumber <= xamlLines.Length)
            {
                int startLine = Math.Max(0, ex.LineNumber - 8);
                int endLine = Math.Min(xamlLines.Length - 1, ex.LineNumber + 8);
                StringBuilder sb = new StringBuilder();
                for (int i = startLine; i <= endLine; i++)
                {
                    string prefix = (i == ex.LineNumber - 1) ? ">> " : "   ";
                    sb.AppendLine(prefix + (i + 1) + "| " + xamlLines[i].TrimEnd());
                }
                snippet = sb.ToString().TrimEnd();
            }
            string rootCause = ex.Message;
            Exception inner = ex.InnerException;
            while (inner != null) { rootCause = inner.Message; inner = inner.InnerException; }
            throw new Exception("AHK_LINE:" + ahkLine + "\nXAML_SNIPPET:\n" + snippet + "\nREASON:\n" + rootCause + "\n\n" + ex.ToString());
        }

        // Bind standard window chrome handlers
        var dragArea = win.FindName("DragArea") as UIElement;
        if (dragArea != null)
        {
            dragArea.MouseLeftButtonDown += (s, e) =>
            {
                // 悬浮窗自行处理拖动：DragMove 对 NoActivate 透明无边框窗口不保证生效
                if (_hud != null)
                {
                    HudBeginDrag(dragArea);
                    e.Handled = true;
                    return;
                }
                try { win.DragMove(); } catch { }
            };
            dragArea.MouseMove += (s, e) => { if (_hudDragging) HudDragTo(); };
            dragArea.MouseLeftButtonUp += (s, e) => { if (_hudDragging) HudEndDrag(dragArea); };
        }
        var btnClose = win.FindName("BtnClose") as ButtonBase;
        if (btnClose != null) btnClose.Click += (s, e) => { try { win.Close(); } catch { } };
        var btnMaximize = win.FindName("BtnMaximize") as ButtonBase;
        if (btnMaximize != null) btnMaximize.Click += (s, e) => { ToggleMaximized(); };
        var btnMinimize = win.FindName("BtnMinimize") as ButtonBase;
        if (btnMinimize != null) btnMinimize.Click += (s, e) => { win.WindowState = WindowState.Minimized; };
        // 主窗 BtnPin 是 CheckBox，由 AHK 按 IsChecked 设 Topmost；面板 Button 仍走引擎翻转。
        var btnPin = win.FindName("BtnPin") as ButtonBase;
        if (btnPin != null && !(btnPin is System.Windows.Controls.CheckBox))
            btnPin.Click += (s, e) => { win.Topmost = !win.Topmost; };

        win.Resources["BaseWindowRadius"] = initialRadius;
        if (Application.Current != null) AhkWpfEngine.SetAppResource("BaseWindowRadius", win.Resources["BaseWindowRadius"]);

        win.StateChanged += (s, e) =>
        {
            SendToAhkAsync("EVENT|" + winId + "|Window|StateChanged|" + win.WindowState.ToString() + "\n");
            UpdateSnapState(win);
            OnWindowStateChanged();
        };
        // 激活/失活必须异步回 AHK：AHK 侧 WinActivate 走 SetForegroundWindow，前台切换会同步等
        // 目标窗口处理 WM_ACTIVATE；此刻再用同步 SendMessage 把事件塞回 AHK，而 AHK 正卡在
        // WinActivate 里没泵消息 —— 两边互等，只能靠系统超时解开（实测 125~170ms/次）。
        win.Activated += (s, e) =>
        {
            SendToAhkAsync("EVENT|" + winId + "|Window|Activated\n");
        };
        win.Deactivated += (s, e) =>
        {
            SendToAhkAsync("EVENT|" + winId + "|Window|Deactivated\n");
        };
        win.LocationChanged += (s, e) => ScheduleSnapState(false);
        win.SizeChanged += (s, e) => ScheduleSnapState(true);

        win.Loaded += (s, e) =>
        {
            IntPtr hwndVal = new WindowInteropHelper(win).Handle;
            InstallWindowHook(hwndVal);
            InstallMonitorContentPassThrough();
            SyncChromeCaption();
            // Async: 避免 CREATE_WINDOW 的 SendMessage 与 LoadedHwnd 回调互相嵌套死锁
            firstFrame.MarkMainLoaded(winId);
            senderQueue.PostLoaded(winId, hwndVal);
            UpdateSnapState(win);
            InheritWindowIconAndTitle(win, ownerHwndStr);
            // 输入限制（Tag="NumOnly" 等）在视觉树建好后一次挂完，主程序只写声明
            AttachInputMasks(win);
            // 换行页签的行横线覆盖层也要等视觉树成型后才找得到
            RmtTabRowLines.Scan(win);
            DumpState("Window", "Loaded");
#if ENABLE_WEBVIEW
            if (hasWebView2) InitializeWebView2IfPresent(win);
#endif
        };
        win.Closing += (s, e) =>
        {
            var ownHwnd = new WindowInteropHelper(win).Owner;
            if (ownHwnd != IntPtr.Zero)
            {
                SetWindowPos(ownHwnd, IntPtr.Zero, 0, 0, 0, 0, 0x0003);
                SetForegroundWindow(ownHwnd);
            }
            // Async: avoid deadlock when AHK closes via synchronous SendMessage(Update Close)
            SendToAhkAsync("EVENT|" + winId + "|Window|Closing\n");
        };
        win.Closed += (s, e) =>
        {
            if (_snapStateTimer != null) { _snapStateTimer.Stop(); _snapStateTimer = null; }
            iconWaiters.Clear();
            XamlDetachAsync();
            ClearLeakedAppImplicitStyles();
            senderQueue.CancelLoaded();
            SendToAhkAsync("EVENT|" + winId + "|Window|Closed\n");
            lock (_activeEngines)
            {
                _activeEngines.Remove(winId);
            }
        };

        // Bind events
        if (!string.IsNullOrEmpty(eventsContent))
        {
            string[] pairs = eventsContent.Split(new[] { ',' }, StringSplitOptions.RemoveEmptyEntries);
            _bindingNames = new System.Collections.Generic.Dictionary<string, DependencyObject>();
            foreach (string p in pairs)
            {
                string evtStr = p;
                int limitFps = 0;
                bool isQueue = false;
                int atIndex = p.IndexOf('@');
                if (atIndex > 0)
                {
                    evtStr = p.Substring(0, atIndex);
                    string limitStr = p.Substring(atIndex + 1);
                    if (limitStr.EndsWith("Q"))
                    {
                        isQueue = true;
                        limitStr = limitStr.Substring(0, limitStr.Length - 1);
                    }
                    int.TryParse(limitStr, out limitFps);
                }
                // 最多拆 2 段：控件名 / 事件名（事件名可含冒号）
                string[] kv = evtStr.Split(new[] { ':' }, 2);
                if (kv.Length == 2) BindEvent(kv[0], kv[1], limitFps, isQueue);
            }
            _bindingNames = null;
        }

        ApplyNativeOwner(win, ownerHwndStr);
        InheritWindowIconAndTitle(win, ownerHwndStr);
#if ENABLE_WEBVIEW
        if (hasWebView2)
            ConfigureWebView2CreationProperties(win);
#endif
        BindPaletteIcons();
        ShowEngineWindow(win, isDaemon, startHidden);
    }

    public void RunEngine(string id, string hwndStr, string trackedCsv, string scriptName, string xamlFilePath, string eventsFilePath, string ownerHwndStr = "0", bool isDaemon = false, double? initialUiScale = null, bool? skipUiScale = null)
    {
        if (EnableLogging)
        {
            try
            {
                var asm = System.Reflection.Assembly.GetExecutingAssembly();
                var names = string.Join(",", asm.GetManifestResourceNames());
                bool bamlExists = false;
                bool xamlExists = false;
                using (var bamlStream = asm.GetManifestResourceStream("app_payload.baml"))
                {
                    bamlExists = bamlStream != null;
                }
                using (var xamlStream = asm.GetManifestResourceStream("app_payload.xaml"))
                {
                    xamlExists = xamlStream != null;
                }
                LogLine("debug", "Engine:Host",
                    "Assembly: " + asm.FullName + "\n" +
                    "Resources: " + names + "\n" +
                    "app_payload.baml exists: " + bamlExists + "\n" +
                    "app_payload.xaml exists: " + xamlExists);
            }
            catch (Exception ex)
            {
                try { System.IO.File.WriteAllText(System.IO.Path.Combine(GetBuildDir(), "xaml_debug_err.log"), ex.ToString()); } catch { }
                LogLine("error", "Engine:Host", "Startup debug dump failed: " + ex.Message + " (dump: xaml_debug_err.log)");
            }
        }

        winId = id; senderQueue = new HostSender((IntPtr)long.Parse(hwndStr));
        lock (_activeEngines)
        {
            _activeEngines[winId] = this;
        }
        tracked = trackedCsv.Split(new[] { ',' }, StringSplitOptions.RemoveEmptyEntries);

        string xamlContent = "";
        string eventsContent = "";

        var resourceNames = System.Reflection.Assembly.GetExecutingAssembly().GetManifestResourceNames();
        bool hasCustomBaml = resourceNames.Contains("app_payload.baml");
        bool hasCustomXaml = resourceNames.Contains("app_payload.xaml");
        bool isCustomEngine = hasCustomBaml || hasCustomXaml;
        bool isBin = !isCustomEngine && !string.IsNullOrEmpty(xamlFilePath) && xamlFilePath.EndsWith(".bin", StringComparison.OrdinalIgnoreCase);
        bool isBaml = hasCustomBaml || (!isCustomEngine && !string.IsNullOrEmpty(xamlFilePath) && xamlFilePath.EndsWith(".baml", StringComparison.OrdinalIgnoreCase));

        if (isCustomEngine && isBaml)
        {
            // Bypass file loading and streams completely
        }
        else if (xamlFilePath == "STREAM")
        {
            HwndSourceParameters parameters = new HwndSourceParameters("MessageReceiver", 0, 0);
            parameters.WindowStyle = 0;
            HwndSource msgWindow = new HwndSource(parameters);

            bool received = false;
            msgWindow.AddHook((IntPtr hwnd, int msg, IntPtr wParam, IntPtr lParam, ref bool handled) =>
            {
                if (msg == 0x004A)
                {
                    try
                    {
                        var cds = (COPYDATASTRUCT)Marshal.PtrToStructure(lParam, typeof(COPYDATASTRUCT));
                        byte[] bytes = new byte[cds.cbData];
                        Marshal.Copy(cds.lpData, bytes, 0, cds.cbData);
                        string text = Encoding.UTF8.GetString(bytes).TrimEnd('\0');
                        if (text.StartsWith("XAML_PAYLOAD|"))
                        {
                            string payload = text.Substring(13);
                            string[] p = payload.Split(new[] { "\n---AHK-XAML-EVENTS---\n" }, 2, StringSplitOptions.None);
                            xamlContent = p[0];
                            if (p.Length > 1)
                            {
                                eventsContent = p[1];
                            }
                            received = true;
                        }
                    }
                    catch { }
                    handled = true;
                }
                return IntPtr.Zero;
            });

            SendToAhk("EVENT|" + winId + "|Engine|Ready|" + msgWindow.Handle.ToString() + "\n");

            DateTime startWait = DateTime.Now;
            while (!received && (DateTime.Now - startWait).TotalSeconds < 10)
            {
                System.Windows.Threading.Dispatcher.CurrentDispatcher.Invoke(System.Windows.Threading.DispatcherPriority.Background, new Action(delegate { }));
                System.Threading.Thread.Sleep(10);
            }
            msgWindow.Dispose();

            if (!received)
            {
                throw new Exception("Timed out waiting for XAML payload stream from AHK.");
            }
        }
        else if (!isCustomEngine && !string.IsNullOrEmpty(xamlFilePath) && System.IO.File.Exists(xamlFilePath))
        {
            if (isBin)
            {
                byte[] compressed = System.IO.File.ReadAllBytes(xamlFilePath);
                string payload = "";
                try
                {
                    using (var ms = new System.IO.MemoryStream(compressed))
                    using (var gz = new System.IO.Compression.GZipStream(ms, System.IO.Compression.CompressionMode.Decompress))
                    using (var reader = new System.IO.StreamReader(gz, Encoding.UTF8))
                    {
                        payload = reader.ReadToEnd();
                    }
                }
                catch (Exception dx)
                {
                    if (EnableLogging)
                    {
                        try { System.IO.File.WriteAllText(System.IO.Path.Combine(GetBuildDir(), "decomp_err.log"), dx.ToString()); } catch { }
                        LogLine("error", "Engine:Host", "Payload decompress failed: " + dx.Message + " (dump: decomp_err.log)");
                    }
                    payload = Encoding.UTF8.GetString(compressed);
                }
                string[] parts = payload.Split(new[] { "\n---AHK-XAML-EVENTS---\n" }, 2, StringSplitOptions.None);
                xamlContent = parts[0];
                if (parts.Length > 1)
                {
                    eventsContent = parts[1];
                }
            }
            else
            {
                xamlContent = System.IO.File.ReadAllText(xamlFilePath, Encoding.UTF8);
            }
        }
        else
        {
            try
            {
                var streamName = (isCustomEngine && hasCustomXaml) ? "app_payload.xaml" : "AppXaml";
                using (var targetStream = System.Reflection.Assembly.GetExecutingAssembly().GetManifestResourceStream(streamName))
                {
                    if (targetStream != null)
                    {
                        using (var reader = new System.IO.StreamReader(targetStream, Encoding.UTF8))
                        {
                            xamlContent = reader.ReadToEnd();
                        }
                    }
                }
            }
            catch (Exception ex)
            {
                if (EnableLogging)
                {
                    try { System.IO.File.WriteAllText(System.IO.Path.Combine(GetBuildDir(), "xaml_load_err.log"), ex.ToString()); } catch { }
                    LogLine("error", "Engine:Host", "Embedded XAML load failed: " + ex.Message + " (dump: xaml_load_err.log)");
                }
            }
        }

        // Load companion event bindings (.events resource or file) if not already set (e.g. from STREAM)
        if (string.IsNullOrEmpty(eventsContent))
        {
            if (isCustomEngine)
            {
                try
                {
                    using (var eventsStream = System.Reflection.Assembly.GetExecutingAssembly().GetManifestResourceStream("app_payload.events"))
                    {
                        if (eventsStream != null)
                        {
                            using (var reader = new System.IO.StreamReader(eventsStream, Encoding.UTF8))
                            {
                                eventsContent = reader.ReadToEnd();
                            }
                        }
                    }
                }
                catch { }
            }
            else if (!string.IsNullOrEmpty(xamlFilePath))
            {
                string eventsPath = System.IO.Path.ChangeExtension(xamlFilePath, ".events");
                if (System.IO.File.Exists(eventsPath))
                {
                    try
                    {
                        eventsContent = System.IO.File.ReadAllText(eventsPath, Encoding.UTF8);
                    }
                    catch { }
                }
            }
        }

        if (!isBin && !isBaml && xamlFilePath != "STREAM" && !string.IsNullOrEmpty(xamlFilePath) &&
            !xamlFilePath.EndsWith(".dll", StringComparison.OrdinalIgnoreCase) &&
            !xamlFilePath.EndsWith(".exe", StringComparison.OrdinalIgnoreCase) &&
            System.IO.File.Exists(xamlFilePath))
        {
            try { System.IO.File.Delete(xamlFilePath); } catch { }
        }

        // BAML fast path — load pre-compiled binary directly, bypass XML parsing entirely
        if (isBaml && (isCustomEngine || (!string.IsNullOrEmpty(xamlFilePath) && System.IO.File.Exists(xamlFilePath))))
        {
            if (Application.Current == null) new Application();
            try
            {
                using (var bamlStream = isCustomEngine ?
                       System.Reflection.Assembly.GetExecutingAssembly().GetManifestResourceStream("app_payload.baml") :
                       System.IO.File.OpenRead(xamlFilePath))
                {
                    var bamlReader = new System.Windows.Baml2006.Baml2006Reader(bamlStream);
                    var objWriter = new System.Xaml.XamlObjectWriter(bamlReader.SchemaContext);
                    while (bamlReader.Read())
                    {
                        objWriter.WriteNode(bamlReader);
                    }
                    win = (Window)objWriter.Result;
                }
                // Baml2006Reader doesn't wire up NameScope properly — FindName() fails.
                // Force a fresh NameScope and recursively register all named FrameworkElements.
                var ns = new NameScope();
                NameScope.SetNameScope(win, ns);
                int nameCount = 0;
                var visited = new System.Collections.Generic.HashSet<object>();
                Action<object> registerAll = null;
                registerAll = (object obj) =>
                {
                    if (obj == null || !visited.Add(obj)) return;
                    var fe = obj as FrameworkElement;
                    if (fe != null)
                    {
                        if (!string.IsNullOrEmpty(fe.Name))
                        {
                            try { ns.RegisterName(fe.Name, fe); nameCount++; } catch { }
                        }
                    }
                    var dobj = obj as DependencyObject;
                    if (dobj != null)
                    {
                        // Walk logical tree children
                        foreach (object child in LogicalTreeHelper.GetChildren(dobj))
                        {
                            registerAll(child);
                        }
                        // Also walk explicit content properties that LogicalTreeHelper may miss
                        var cc = dobj as System.Windows.Controls.ContentControl;
                        if (cc != null && cc.Content != null) registerAll(cc.Content);
                        var dec = dobj as System.Windows.Controls.Decorator;
                        if (dec != null && dec.Child != null) registerAll(dec.Child);
                        var panel = dobj as System.Windows.Controls.Panel;
                        if (panel != null)
                        {
                            foreach (UIElement c in panel.Children) registerAll(c);
                        }
                        var ic = dobj as ItemsControl;
                        if (ic != null)
                        {
                            foreach (object item in ic.Items) registerAll(item);
                        }
                    }
                };
                registerAll(win);
                if (EnableLogging)
                {
                    try
                    {
                        LogLine("debug", "Engine:Host",
                            "BAML NameScope: registered " + nameCount + " names. FindName test DGX_Table_List=" + (win.FindName("DGX_Table_List") != null));
                    }
                    catch { }
                }
                SyncWindowResourcesToApp(win);
                // Re-apply WindowChrome (stripped during BAML compilation)
                if (win.WindowStyle == WindowStyle.None && !win.AllowsTransparency)
                {
                    var chrome = new System.Windows.Shell.WindowChrome();
                    // GlassFrame=0 禁用 DWM 系统玻璃（Win11 下 GlassFrame=-1 的系统玻璃色偏紫，首帧会闪紫）
                    // UseAeroCaptionButtons 默认 true。Win10 会在标题栏右侧留出系统按钮空位，
                    // 自定义按钮被盖住或裁掉；Win11 没有这块空位，所以同一窗口两边看起来不一样。
                    chrome.UseAeroCaptionButtons = false;
                    chrome.GlassFrameThickness = new Thickness(0);
                    chrome.ResizeBorderThickness = new Thickness(6); // 四角缩放
                    double captionHeight = 30;
                    try
                    {
                        if (win.Resources.Contains("TitleBarHeight"))
                        {
                            captionHeight = System.Convert.ToDouble(win.Resources["TitleBarHeight"]);
                        }
                        else if (Application.Current.Resources.Contains("TitleBarHeight"))
                        {
                            captionHeight = System.Convert.ToDouble(Application.Current.Resources["TitleBarHeight"]);
                        }
                    }
                    catch { }
                    chrome.CaptionHeight = captionHeight;
                    try { chrome.CornerRadius = (CornerRadius)Application.Current.Resources["WindowRadius"]; } catch { chrome.CornerRadius = new CornerRadius(12); }
                    System.Windows.Shell.WindowChrome.SetWindowChrome(win, chrome);
                    // Re-apply IsHitTestVisibleInChrome on known buttons
                    foreach (string btnName in new[] { "BtnToggleSidebar", "BtnClose", "BtnClosePanel", "BtnWinClose", "BtnMinimize", "BtnMaximize", "BtnPin" })
                    {
                        var el = win.FindName(btnName) as System.Windows.IInputElement;
                        if (el != null) System.Windows.Shell.WindowChrome.SetIsHitTestVisibleInChrome(el, true);
                    }
                }
            }
            catch (Exception bamlEx)
            {
                // BAML load failed — log and fall through to text-based loading
                if (EnableLogging)
                {
                    try
                    {
                        System.IO.File.AppendAllText(
                            System.IO.Path.Combine(GetBuildDir(), "baml_err.log"),
                            DateTime.Now + " BAML load failed: " + bamlEx.ToString() + "\n"
                        );
                        LogLine("warn", "Engine:Host", "BAML load failed, falling back to text XAML: " + bamlEx.Message + " (dump: baml_err.log)");
                    }
                    catch { }
                }
                // Try falling back to .xaml companion file
                string fallbackXaml = System.IO.Path.ChangeExtension(xamlFilePath, ".xaml");
                if (System.IO.File.Exists(fallbackXaml))
                {
                    xamlContent = System.IO.File.ReadAllText(fallbackXaml, Encoding.UTF8);
#if ENABLE_WEBVIEW
                    PreprocessXamlAndExtractWebViewSources(ref xamlContent);
#endif
                    byte[] fb = Encoding.UTF8.GetBytes(xamlContent);
                    using (var stream = new System.IO.MemoryStream(fb))
                    {
                        win = (Window)XamlReader.Load(stream);
                    }
                    SyncWindowResourcesToApp(win);
                }
            }
        }
        else
        {
            // Text-based path (existing behavior)
            if (EnableLogging)
            {
                try { System.IO.File.WriteAllText(System.IO.Path.Combine(GetBuildDir(), "xaml_content_debug.log"), xamlContent ?? "NULL"); } catch { }
                LogLine("debug", "Engine:Host", "XAML content dump written: xaml_content_debug.log (" + (xamlContent == null ? 0 : xamlContent.Length) + " chars)");
            }
            byte[] xamlBytes;
            if (string.IsNullOrWhiteSpace(xamlContent))
            {
                xamlBytes = Encoding.UTF8.GetBytes("<Window xmlns=\"http://schemas.microsoft.com/winfx/2006/xaml/presentation\" />");
            }
            else
            {
#if ENABLE_WEBVIEW
                PreprocessXamlAndExtractWebViewSources(ref xamlContent);
#endif
                xamlBytes = Encoding.UTF8.GetBytes(xamlContent);
            }
            if (Application.Current == null) new Application();
            try
            {
                using (var stream = new System.IO.MemoryStream(xamlBytes))
                {
                    win = (Window)XamlReader.Load(stream);
                }
                SyncWindowResourcesToApp(win);
                xamlContent = null;
                xamlBytes = null;
                GC.Collect();
            }
            catch (XamlParseException ex)
            {
                string[] xamlLines = Encoding.UTF8.GetString(xamlBytes).Replace("\r\n", "\n").Split('\n');
                string snippet = "Unknown";
                string ahkLine = "Unknown";
                if (ex.LineNumber > 0 && ex.LineNumber <= xamlLines.Length)
                {
                    int startLine = Math.Max(0, ex.LineNumber - 8);
                    int endLine = Math.Min(xamlLines.Length - 1, ex.LineNumber + 8);
                    StringBuilder sb = new StringBuilder();
                    for (int i = startLine; i <= endLine; i++)
                    {
                        string prefix = (i == ex.LineNumber - 1) ? ">> " : "   ";
                        sb.AppendLine(prefix + (i + 1) + "| " + xamlLines[i].TrimEnd());
                    }
                    snippet = sb.ToString().TrimEnd();

                    string errLine = xamlLines[ex.LineNumber - 1];
                    int idx1 = errLine.IndexOf("<!-- [ahk:");
                    if (idx1 != -1)
                    {
                        int idx2 = errLine.IndexOf("] -->", idx1);
                        if (idx2 != -1) ahkLine = errLine.Substring(idx1 + 10, idx2 - (idx1 + 10));
                    }
                    else
                    {
                        for (int i = ex.LineNumber - 1; i >= 0; i--)
                        {
                            int i1 = xamlLines[i].IndexOf("<!-- [ahk:");
                            if (i1 != -1)
                            {
                                int i2 = xamlLines[i].IndexOf("] -->", i1);
                                if (i2 != -1)
                                {
                                    ahkLine = "~" + xamlLines[i].Substring(i1 + 10, i2 - (i1 + 10));
                                    break;
                                }
                            }
                        }
                    }
                }
                string rootCause = ex.Message;
                Exception inner = ex.InnerException;
                while (inner != null) { rootCause = inner.Message; inner = inner.InnerException; }
                throw new Exception("AHK_LINE:" + ahkLine + "\nXAML_SNIPPET:\n" + snippet + "\nREASON:\n" + rootCause + "\n\n" + ex.ToString());
            }
        } // end text-based path
        if (!string.IsNullOrEmpty(scriptName))
        {
            string dumpPath = System.IO.Path.Combine(GetBuildDir(), "AhkWpf_StateDump_" + scriptName + ".ini");
            if (System.IO.File.Exists(dumpPath))
            {
                try
                {
                    string[] lines = System.IO.File.ReadAllLines(dumpPath);
                    System.IO.File.Delete(dumpPath);
                    foreach (string line in lines)
                    {
                        string[] p = line.Split(new[] { '=' }, 2);
                        if (p.Length == 2)
                        {
                            var ctrl = win.FindName(p[0]);
                            if (ctrl != null)
                            {
                                string val = Encoding.UTF8.GetString(Convert.FromBase64String(p[1]));
                                if (ctrl is TextBox) ((TextBox)ctrl).Text = val;
                                else if (ctrl is PasswordBox) ((PasswordBox)ctrl).Password = val;
                                else if (ctrl is ToggleButton) { bool b; if (bool.TryParse(val, out b)) ((ToggleButton)ctrl).IsChecked = b; }
                                else if (ctrl is RangeBase) { double d; if (double.TryParse(val, out d)) ((RangeBase)ctrl).Value = d; }
                                else if (ctrl is ComboBox)
                                {
                                    ComboBox cb = (ComboBox)ctrl;
                                    bool found = false;
                                    foreach (var item in cb.Items)
                                    {
                                        ComboBoxItem cbi = item as ComboBoxItem;
                                        if (cbi != null && cbi.Content != null && cbi.Content.ToString() == val) { cb.SelectedItem = item; found = true; break; }
                                    }
                                    if (!found) cb.Text = val;
                                }
                            }
                        }
                    }
                }
                catch { }
            }
        }

        var dragArea = win.FindName("DragArea") as UIElement;
        if (dragArea != null) dragArea.MouseLeftButtonDown += (s, e) => { try { win.DragMove(); } catch { } };

        var txtLogo = win.FindName("TxtLogo") as UIElement;
        if (txtLogo != null) txtLogo.MouseLeftButtonDown += (s, e) => { try { win.DragMove(); } catch { } };

        var btnClose = win.FindName("BtnClose") as ButtonBase;
        if (btnClose != null) btnClose.Click += (s, e) => { try { win.Close(); } catch { } };

        var btnMaximize = win.FindName("BtnMaximize") as ButtonBase;
        if (btnMaximize != null) btnMaximize.Click += (s, e) => { ToggleMaximized(); };

        var btnMinimize = win.FindName("BtnMinimize") as ButtonBase;
        if (btnMinimize != null) btnMinimize.Click += (s, e) => { win.WindowState = WindowState.Minimized; };
        // 主窗 BtnPin 是 CheckBox，由 AHK 按 IsChecked 设 Topmost；面板 Button 仍走引擎翻转。
        var btnPin = win.FindName("BtnPin") as ButtonBase;
        if (btnPin != null && !(btnPin is System.Windows.Controls.CheckBox))
            btnPin.Click += (s, e) => { win.Topmost = !win.Topmost; };

        win.Resources["BaseWindowRadius"] = new CornerRadius(12);
        if (Application.Current != null) AhkWpfEngine.SetAppResource("BaseWindowRadius", win.Resources["BaseWindowRadius"]);

        win.StateChanged += (s, e) =>
        {
            SendToAhkAsync("EVENT|" + winId + "|Window|StateChanged|" + win.WindowState.ToString() + "\n");
            UpdateSnapState(win);
            OnWindowStateChanged();
        };
        // 激活/失活必须异步回 AHK：AHK 侧 WinActivate 走 SetForegroundWindow，前台切换会同步等
        // 目标窗口处理 WM_ACTIVATE；此刻再用同步 SendMessage 把事件塞回 AHK，而 AHK 正卡在
        // WinActivate 里没泵消息 —— 两边互等，只能靠系统超时解开（实测 125~170ms/次）。
        win.Activated += (s, e) =>
        {
            SendToAhkAsync("EVENT|" + winId + "|Window|Activated\n");
        };
        win.Deactivated += (s, e) =>
        {
            SendToAhkAsync("EVENT|" + winId + "|Window|Deactivated\n");
        };
        win.LocationChanged += (s, e) => ScheduleSnapState(false);
        win.SizeChanged += (s, e) => ScheduleSnapState(true);

        win.Loaded += (s, e) =>
        {
            IntPtr hwnd = new WindowInteropHelper(win).Handle;
            InstallWindowHook(hwnd);
            InstallMonitorContentPassThrough();
            SyncChromeCaption();
            // Async: 避免 CREATE_WINDOW 的 SendMessage 与 LoadedHwnd 回调互相嵌套死锁
            senderQueue.PostLoaded(winId, hwnd);
            UpdateSnapState(win);
            InheritWindowIconAndTitle(win, ownerHwndStr);
            // 输入限制（Tag="NumOnly" 等）在视觉树建好后一次挂完，主程序只写声明
            AttachInputMasks(win);
            // 换行页签的行横线覆盖层也要等视觉树成型后才找得到
            RmtTabRowLines.Scan(win);
            DumpState("Window", "Loaded");
#if ENABLE_WEBVIEW
            InitializeWebView2IfPresent(win);
#endif

            // Aggressively flush the working set from RAM (WPF caches huge amounts of unused startup structures)
            var timer = new System.Windows.Threading.DispatcherTimer { Interval = TimeSpan.FromSeconds(1.5) };
            timer.Tick += (sender, args) =>
            {
                timer.Stop();
                // 不再对 ShowInTaskbar 窗做 Topmost 翻转：会把任务栏图标再顶一次并闪一下。
                // 窗口在 Show 时已经正常激活，这里也不再补 Activate。
                try { System.Runtime.GCSettings.LargeObjectHeapCompactionMode = System.Runtime.GCLargeObjectHeapCompactionMode.CompactOnce; } catch { }
                GC.Collect(GC.MaxGeneration, GCCollectionMode.Forced, true, true);
                GC.WaitForPendingFinalizers();
                GC.Collect();
                try { EmptyWorkingSet(System.Diagnostics.Process.GetCurrentProcess().Handle); } catch { }
            };
            timer.Start();
        };
        win.Closing += (s, e) =>
        {
            var ownerHwnd = new System.Windows.Interop.WindowInteropHelper(win).Owner;
            if (ownerHwnd != IntPtr.Zero)
            {
                SetWindowPos(ownerHwnd, IntPtr.Zero, 0, 0, 0, 0, 0x0003);
                SetForegroundWindow(ownerHwnd);
            }
            // Async: avoid deadlock when AHK closes via synchronous SendMessage(Update Close)
            SendToAhkAsync("EVENT|" + winId + "|Window|Closing\n");
        };
        win.Closed += (s, e) =>
        {
            if (_snapStateTimer != null) { _snapStateTimer.Stop(); _snapStateTimer = null; }
            XamlDetachAsync();
            ClearLeakedAppImplicitStyles();
            senderQueue.CancelLoaded();
            SendToAhkAsync("EVENT|" + winId + "|Window|Closed\n");
            lock (_activeEngines)
            {
                _activeEngines.Remove(winId);
            }
        };

        // Unified event binding — merge all event sources
        // eventsContent may come from: inline data, .bin, or BAML companion .events file
        // eventsFilePath may be: a file path, CSV event data, or "none"
        string allEvents = eventsContent ?? "";
        if (!string.IsNullOrEmpty(eventsFilePath) && eventsFilePath != "none")
        {
            if (System.IO.File.Exists(eventsFilePath))
            {
                // It's a file path — read and delete
                string fileEvents = System.IO.File.ReadAllText(eventsFilePath);
                try { System.IO.File.Delete(eventsFilePath); } catch { }
                allEvents = string.IsNullOrEmpty(allEvents) ? fileEvents : allEvents + "," + fileEvents;
            }
            else if (eventsFilePath.Contains(":"))
            {
                // It's inline CSV event data (e.g. "Window:Loaded,BtnClose:Click")
                allEvents = string.IsNullOrEmpty(allEvents) ? eventsFilePath : allEvents + "," + eventsFilePath;
            }
        }
        if (!string.IsNullOrEmpty(allEvents))
        {
            string[] pairs = allEvents.Split(new[] { ',' }, StringSplitOptions.RemoveEmptyEntries);
            var bound = new System.Collections.Generic.HashSet<string>();
            foreach (string p in pairs)
            {
                string evtStr = p;
                int limitFps = 0;
                bool isQueue = false;
                int atIndex = p.IndexOf('@');
                if (atIndex > 0)
                {
                    evtStr = p.Substring(0, atIndex);
                    string limitStr = p.Substring(atIndex + 1);
                    if (limitStr.EndsWith("Q"))
                    {
                        isQueue = true;
                        limitStr = limitStr.Substring(0, limitStr.Length - 1);
                    }
                    int.TryParse(limitStr, out limitFps);
                }
                // 最多拆 2 段：控件名 / 事件名（事件名可含冒号）
                string[] kv = evtStr.Split(new[] { ':' }, 2);
                if (kv.Length == 2) BindEvent(kv[0], kv[1], limitFps, isQueue);
            }
        }

        ApplyNativeOwner(win, ownerHwndStr);

        eventsContent = null;

        InheritWindowIconAndTitle(win, ownerHwndStr);
#if ENABLE_WEBVIEW
        ConfigureWebView2CreationProperties(win);
#endif
        if (initialUiScale.HasValue && IsUiScalePreset(initialUiScale.Value)) win.Resources["RmtUiScale"] = initialUiScale.Value;
        if (skipUiScale.HasValue) win.Resources["RmtSkipUiScale"] = skipUiScale.Value;
        ShowEngineWindow(win, isDaemon);
    }

    // 失效/子窗口句柄不能当 Owner：CreateWindowEx 会抛「无效的窗口句柄」并打崩引擎。
    private static IntPtr ResolveOwnerHwnd(string ownerHwndStr)
    {
        if (string.IsNullOrEmpty(ownerHwndStr) || ownerHwndStr == "0")
            return IntPtr.Zero;
        try
        {
            IntPtr hwnd = new IntPtr(long.Parse(ownerHwndStr));
            if (hwnd == IntPtr.Zero || !IsWindow(hwnd))
                return IntPtr.Zero;
            const int GWL_STYLE = -16;
            const int WS_CHILD = 0x40000000;
            if ((GetWindowLong(hwnd, GWL_STYLE) & WS_CHILD) != 0)
            {
                IntPtr root = GetAncestor(hwnd, 2); // GA_ROOT
                if (root != IntPtr.Zero && IsWindow(root) && (GetWindowLong(root, GWL_STYLE) & WS_CHILD) == 0)
                    return root;
                return IntPtr.Zero;
            }
            return hwnd;
        }
        catch
        {
            return IntPtr.Zero;
        }
    }

    private static void ApplyNativeOwner(Window win, string ownerHwndStr)
    {
        IntPtr oHwnd = ResolveOwnerHwnd(ownerHwndStr);
        if (oHwnd == IntPtr.Zero)
            return;
        try
        {
            win.Resources["OriginalNativeOwner"] = oHwnd;
            new WindowInteropHelper(win).Owner = oHwnd;
        }
        catch { }
    }

    // Keep the unconstrained normal size separate from the last applied (possibly clamped)
    // size. Multiplying the latter on each preset change permanently shrinks large dialogs.
    bool _uiScalePrepared, _uiScaleReady, _uiScaleBusy, _uiScaleFluid;
    bool _maxSavedSizeToContentSet;
    SizeToContent _maxSavedSizeToContent;
    double _uiScaleFactor = 1, _uiScaleVisual = 1;
    double _uiScaleBaseWidth, _uiScaleBaseHeight;
    double _uiScaleMinWidth, _uiScaleMinHeight, _uiScaleMaxWidth, _uiScaleMaxHeight;
    Transform _uiScaleOriginalTransform;

    private static bool IsUiScalePreset(double value)
    {
        return value == 0.8 || value == 0.9 || value == 1 || value == 1.1 || value == 1.2 || value == 1.3;
    }

    private bool SkipUiScale()
    {
        return win == null || win.AllowsTransparency
            || (win.Resources["RmtSkipUiScale"] is bool && (bool)win.Resources["RmtSkipUiScale"]);
    }

    private void PrepareWindowUiScale()
    {
        if (_uiScalePrepared || win == null) return;
        _uiScalePrepared = true;
        FluentIconTypography.EnsureLoadedHook();
        MacroRowLayout.EnsureHook();
        EnsureUiScalePopupHooks();
        bool skip = SkipUiScale();
        var root = win.Content as FrameworkElement;
        if (root == null) return;
        _uiScaleFluid = win.Resources["RmtFluidDialogLayout"] is bool && (bool)win.Resources["RmtFluidDialogLayout"];
        // 窗口大小只由打开尺寸、拖边拉伸和最大化决定；界面缩放只改字号与控件尺寸。
        if (skip) return;
        _uiScaleReady = true;
        _uiScaleOriginalTransform = root.LayoutTransform;
        _uiScaleMinWidth = win.MinWidth;
        _uiScaleMinHeight = win.MinHeight;
        _uiScaleMaxWidth = win.MaxWidth;
        _uiScaleMaxHeight = win.MaxHeight;
        _uiScaleBaseWidth = win.Width;
        _uiScaleBaseHeight = win.Height;
        double initial = win.Resources["RmtUiScale"] is double ? (double)win.Resources["RmtUiScale"] : 1;
        if (!IsUiScalePreset(initial)) initial = 1;
        ApplyUiScale(initial, true);
        // Loaded runs before the first frame is revealed. It also resolves SizeToContent,
        // native chrome insets, centered placement and the window's actual monitor/DPI.
        win.Loaded += (s, e) => { ApplyUiScale(_uiScaleFactor, true); };
        WindowState lastState = win.WindowState;
        win.StateChanged += (s, e) =>
        {
            WindowState previousState = lastState;
            lastState = win.WindowState;
            if (win.WindowState == WindowState.Minimized) return;
            // A user may resize and immediately maximize without any query or preset command.
            // At StateChanged ActualWidth is already maximized, but RestoreBounds is still normal.
            if (!_uiScaleBusy && !SkipUiScale()
                && previousState == WindowState.Normal && win.IsLoaded && win.WindowState != WindowState.Normal)
            {
                Rect restore = win.RestoreBounds;
                if (restore.Width > 1)
                    _uiScaleBaseWidth = restore.Width / _uiScaleFactor;
                if (restore.Height > 1)
                    _uiScaleBaseHeight = restore.Height / _uiScaleFactor;
            }
        };
    }

    [DllImport("user32.dll", EntryPoint = "MonitorFromRect")]
    private static extern IntPtr UiScaleMonitorFromRect(ref RECT rect, int flags);
    [DllImport("user32.dll", EntryPoint = "GetDpiForWindow")]
    private static extern uint UiScaleGetDpiForWindow(IntPtr hwnd);
    [DllImport("gdi32.dll", EntryPoint = "GetDeviceCaps")]
    private static extern int UiScaleGetDeviceCaps(IntPtr dc, int index);

    internal static double UiScaleSystemDpi()
    {
        // GetDpiForWindow/GetDpiForSystem do not exist on Windows 7.
        IntPtr dc = GetDC(IntPtr.Zero);
        if (dc == IntPtr.Zero) return 1;
        try { return Math.Max(96, UiScaleGetDeviceCaps(dc, 88)) / 96.0; } // LOGPIXELSX
        finally { ReleaseDC(IntPtr.Zero, dc); }
    }

    private Rect UiScaleWorkArea()
    {
        var helper = new WindowInteropHelper(win);
        IntPtr hwnd = helper.Handle;
        if (hwnd == IntPtr.Zero) hwnd = helper.Owner;
        IntPtr monitor = MonitorFromWindow(hwnd, 2);
        double dpiX = UiScaleSystemDpi(), dpiY = dpiX;
        var source = PresentationSource.FromVisual(win);
        if (source != null && source.CompositionTarget != null)
        {
            dpiX = source.CompositionTarget.TransformToDevice.M11;
            dpiY = source.CompositionTarget.TransformToDevice.M22;
        }
        else if (hwnd != IntPtr.Zero)
        {
            try { uint dpi = UiScaleGetDpiForWindow(hwnd); if (dpi > 0) dpiX = dpiY = dpi / 96.0; } catch { }
        }
        if (helper.Handle == IntPtr.Zero && helper.Owner == IntPtr.Zero && !double.IsNaN(win.Left) && !double.IsNaN(win.Top))
        {
            RECT rect = new RECT();
            rect.left = (int)(win.Left * dpiX); rect.top = (int)(win.Top * dpiY);
            rect.right = rect.left + (int)(Math.Max(1, double.IsNaN(win.Width) ? 1 : win.Width) * dpiX);
            rect.bottom = rect.top + (int)(Math.Max(1, double.IsNaN(win.Height) ? 1 : win.Height) * dpiY);
            monitor = UiScaleMonitorFromRect(ref rect, 2);
        }
        MONITORINFO info = new MONITORINFO();
        info.cbSize = Marshal.SizeOf(typeof(MONITORINFO));
        if (monitor != IntPtr.Zero && GetMonitorInfo(monitor, ref info))
            return new Rect(info.rcWork.left / dpiX, info.rcWork.top / dpiY,
                (info.rcWork.right - info.rcWork.left) / dpiX, (info.rcWork.bottom - info.rcWork.top) / dpiY);
        return SystemParameters.WorkArea;
    }

    private sealed class UiMetricBase
    {
        public double Font = double.NaN, LineHeight = double.NaN, H = double.NaN, MinH = double.NaN, MaxH = double.NaN;
        public double W = double.NaN, MinW = double.NaN, Track = double.NaN, PadL = double.NaN;
        public double KeyboardX = double.NaN, KeyboardY = double.NaN;
        public Thickness Pad;
    }
    private static readonly System.Runtime.CompilerServices.ConditionalWeakTable<DependencyObject, UiMetricBase> _uiMetricBases
        = new System.Runtime.CompilerServices.ConditionalWeakTable<DependencyObject, UiMetricBase>();

    private void ApplyUiMetrics(double factor)
    {
        ApplyUiMetricElement(win, factor);
        WalkLogicalTree(win, node => ApplyUiMetricElement(node, factor));
        WalkVisualTree(win, node => ApplyUiMetricElement(node, factor));
    }

    // 动态注入的元素（AddXamlItem / InsertXamlItem）插入后单独缩放一次。
    // 界面缩放只有「遍历」这一个通道：窗口加载时整树走一遍，注入后对新增子树再走一遍。
    internal void ApplyUiMetricsTo(FrameworkElement element)
    {
        if (element == null || !_uiScaleReady || win == null) return;
        double factor = _uiScaleFactor;
        if (!(factor > 0) || Math.Abs(factor - 1) < 0.001) return;
        ApplyUiMetricElement(element, factor);
        WalkLogicalTree(element, node => ApplyUiMetricElement(node, factor));
        WalkVisualTree(element, node => ApplyUiMetricElement(node, factor));
    }

    private static bool UiMetricSkipBox(FrameworkElement fe)
    {
        return fe is Window || fe is ScrollViewer || fe is ListBox || fe is ListView
            || fe is TabControl || fe is RichTextBox || fe is Frame
            || fe is DocumentViewer || fe is WebBrowser || fe is ToolTip || fe is ContextMenu;
    }

    private static void ApplyUiMetricElement(DependencyObject node, double factor)
    {
        if (node == null || !(factor > 0)) return;
        if (node is RowDefinition || node is ColumnDefinition)
        {
            ApplyUiMetricTrack(node, factor, node is RowDefinition);
            return;
        }
        var fe = node as FrameworkElement;
        if (fe == null) return;
        if (fe is ToolTip || fe is ContextMenu) return;
        ApplyUiMetricFont(fe, factor);
        ApplyUiMetricLineHeight(fe, factor);
        FluentIconTypography.Apply(fe);
        if (fe is Window || UiMetricSkipBox(fe)) return;
        // The key picker is a fixed-coordinate drawing: scale its coordinates and
        // complete canvas together with every key (including the wide Space key).
        // A surrounding Viewbox fits that complete drawing into the viewport.
        var keyboard = fe as Canvas;
        var keyboardParent = fe.Parent as Canvas;
        bool isKeyboardCanvas = keyboard != null && string.Equals(keyboard.Tag as string, "RmtKeyboardLayout", StringComparison.Ordinal);
        bool isKeyboardKey = keyboardParent != null && string.Equals(keyboardParent.Tag as string, "RmtKeyboardLayout", StringComparison.Ordinal);
        if (isKeyboardCanvas || isKeyboardKey)
        {
            ApplyUiMetricLength(fe, FrameworkElement.WidthProperty, factor, double.PositiveInfinity, true);
            ApplyUiMetricLength(fe, FrameworkElement.HeightProperty, factor, double.PositiveInfinity, true);
            ApplyUiMetricLength(fe, FrameworkElement.MinHeightProperty, factor, double.PositiveInfinity, false);
            ApplyUiMetricPadding(fe, factor);
            if (isKeyboardKey)
            {
                UiMetricBase keyData = _uiMetricBases.GetOrCreateValue(fe);
                if (double.IsNaN(keyData.KeyboardX)) keyData.KeyboardX = Canvas.GetLeft(fe);
                if (double.IsNaN(keyData.KeyboardY)) keyData.KeyboardY = Canvas.GetTop(fe);
                if (!double.IsNaN(keyData.KeyboardX)) Canvas.SetLeft(fe, keyData.KeyboardX * factor);
                if (!double.IsNaN(keyData.KeyboardY)) Canvas.SetTop(fe, keyData.KeyboardY * factor);
            }
            return;
        }
        ApplyUiMetricLength(fe, FrameworkElement.HeightProperty, factor, 96, true);
        ApplyUiMetricLength(fe, FrameworkElement.MinHeightProperty, factor, 96, false);
        ApplyUiMetricLength(fe, FrameworkElement.MaxHeightProperty, factor, 96, false);
        // 宽度对所有元素一视同仁：面板若声明了绝对值宽度（如图标容器的 Grid 16×16）
        // 同样要缩放，否则高度变大、宽度不变，图标会被横向压扁。
        // 拉伸容器（Width=* / Auto / 绑定）不是数值，ApplyUiMetricLength 内部会跳过。
        double maxW = fe is Border ? 48 : 160;
        ApplyUiMetricLength(fe, FrameworkElement.WidthProperty, factor, maxW, true);
        ApplyUiMetricLength(fe, FrameworkElement.MinWidthProperty, factor, maxW, false);
        ApplyUiMetricPadding(fe, factor);
        var grid = fe as Grid;
        if (grid == null) return;
        foreach (var rd in grid.RowDefinitions) ApplyUiMetricTrack(rd, factor, true);
        foreach (var cd in grid.ColumnDefinitions) ApplyUiMetricTrack(cd, factor, false);
    }

    private static void ApplyUiMetricFont(DependencyObject node, double factor)
    {
        UiMetricBase data = _uiMetricBases.GetOrCreateValue(node);
        if (double.IsNaN(data.Font))
        {
            var src = DependencyPropertyHelper.GetValueSource(node, TextElement.FontSizeProperty);
            object raw = node.GetValue(TextElement.FontSizeProperty);
            bool fromTemplate = src.BaseValueSource == BaseValueSource.ParentTemplate
                || src.BaseValueSource == BaseValueSource.ParentTemplateTrigger
                || src.BaseValueSource == BaseValueSource.StyleTrigger;
            bool setHere = src.BaseValueSource == BaseValueSource.Local || src.BaseValueSource == BaseValueSource.Style || fromTemplate;
            var fe = node as FrameworkElement;
            if (src.IsExpression || !setHere || !(raw is double) || double.IsNaN((double)raw) || (double)raw <= 0)
            {
                if (fe == null || fe.IsLoaded) data.Font = -1;
            }
            else
                data.Font = (double)raw;
        }
        if (double.IsNaN(data.Font) || data.Font <= 0) return;
        double next = data.Font * factor;
        object cur = node.GetValue(TextElement.FontSizeProperty);
        if (!(cur is double) || Math.Abs((double)cur - next) > 0.05)
            node.SetValue(TextElement.FontSizeProperty, next);
    }

    // 显式行高与字号同倍率缩放，避免 Fluent 字形被固定行框挤偏；Auto 和绑定由 WPF 自行计算。
    private static void ApplyUiMetricLineHeight(FrameworkElement element, double factor)
    {
        var text = element as TextBlock;
        if (text == null) return;
        UiMetricBase data = _uiMetricBases.GetOrCreateValue(text);
        if (double.IsNaN(data.LineHeight))
        {
            var src = DependencyPropertyHelper.GetValueSource(text, TextBlock.LineHeightProperty);
            double current = text.LineHeight;
            bool setHere = src.BaseValueSource == BaseValueSource.Local || src.BaseValueSource == BaseValueSource.Style
                || src.BaseValueSource == BaseValueSource.ParentTemplate || src.BaseValueSource == BaseValueSource.ParentTemplateTrigger
                || src.BaseValueSource == BaseValueSource.StyleTrigger;
            if (src.IsExpression || !setHere || double.IsNaN(current) || current <= 0)
            {
                if (text.IsLoaded) data.LineHeight = -1;
            }
            else
                data.LineHeight = current;
        }
        if (double.IsNaN(data.LineHeight) || data.LineHeight <= 0) return;
        double next = data.LineHeight * factor;
        if (Math.Abs(text.LineHeight - next) > 0.05)
            text.LineHeight = next;
    }

    private static void ApplyUiMetricLength(FrameworkElement fe, DependencyProperty prop, double factor, double cap, bool heightLike)
    {
        UiMetricBase data = _uiMetricBases.GetOrCreateValue(fe);
        double stored = heightLike && prop == FrameworkElement.HeightProperty ? data.H
            : prop == FrameworkElement.MinHeightProperty ? data.MinH
            : prop == FrameworkElement.MaxHeightProperty ? data.MaxH
            : prop == FrameworkElement.WidthProperty ? data.W : data.MinW;
        if (double.IsNaN(stored))
        {
            var src = DependencyPropertyHelper.GetValueSource(fe, prop);
            object raw = fe.GetValue(prop);
            double n = raw is double ? (double)raw : double.NaN;
            bool setHere = src.BaseValueSource == BaseValueSource.Local || src.BaseValueSource == BaseValueSource.Style
                || src.BaseValueSource == BaseValueSource.ParentTemplate || src.BaseValueSource == BaseValueSource.ParentTemplateTrigger;
            if (src.IsExpression || !setHere || double.IsNaN(n) || n <= 0 || n > cap)
            {
                if (fe.IsLoaded) stored = -1;
            }
            else
                stored = n;
            if (prop == FrameworkElement.HeightProperty) data.H = stored;
            else if (prop == FrameworkElement.MinHeightProperty) data.MinH = stored;
            else if (prop == FrameworkElement.MaxHeightProperty) data.MaxH = stored;
            else if (prop == FrameworkElement.WidthProperty) data.W = stored;
            else data.MinW = stored;
        }
        if (double.IsNaN(stored) || stored <= 0) return;
        double next = stored * factor;
        object cur = fe.GetValue(prop);
        if (!(cur is double) || Math.Abs((double)cur - next) > 0.05)
            fe.SetValue(prop, next);
    }

    private static void ApplyUiMetricPadding(FrameworkElement fe, double factor)
    {
        DependencyProperty prop = fe is Control ? Control.PaddingProperty : fe is Border ? Border.PaddingProperty : null;
        if (prop == null) return;
        UiMetricBase data = _uiMetricBases.GetOrCreateValue(fe);
        if (double.IsNaN(data.PadL))
        {
            var src = DependencyPropertyHelper.GetValueSource(fe, prop);
            object raw = fe.GetValue(prop);
            bool setHere = src.BaseValueSource == BaseValueSource.Local || src.BaseValueSource == BaseValueSource.Style
                || src.BaseValueSource == BaseValueSource.ParentTemplate || src.BaseValueSource == BaseValueSource.ParentTemplateTrigger;
            if (src.IsExpression || !setHere || !(raw is Thickness))
            {
                if (fe.IsLoaded) data.PadL = -1;
            }
            else
            {
                data.Pad = (Thickness)raw;
                data.PadL = data.Pad.Left + data.Pad.Top + data.Pad.Right + data.Pad.Bottom;
                if (data.PadL <= 0) data.PadL = -1;
            }
        }
        if (double.IsNaN(data.PadL) || data.PadL <= 0) return;
        var next = new Thickness(data.Pad.Left * factor, data.Pad.Top * factor, data.Pad.Right * factor, data.Pad.Bottom * factor);
        object cur = fe.GetValue(prop);
        if (!(cur is Thickness) || !next.Equals((Thickness)cur))
            fe.SetValue(prop, next);
    }

    private static void ApplyUiMetricTrack(DependencyObject node, double factor, bool row)
    {
        // Width/Height bindings own adaptive tracks; a local scaled value would detach them.
        if (DependencyPropertyHelper.GetValueSource(node, row ? RowDefinition.HeightProperty : ColumnDefinition.WidthProperty).IsExpression)
            return;
        UiMetricBase data = _uiMetricBases.GetOrCreateValue(node);
        double cap = row ? 96 : 140;
        if (double.IsNaN(data.Track))
        {
            GridLength length = row ? ((RowDefinition)node).Height : ((ColumnDefinition)node).Width;
            data.Track = (length.IsAbsolute && length.Value > 0 && length.Value <= cap) ? length.Value : -1;
        }
        if (data.Track <= 0) return;
        var next = new GridLength(data.Track * factor);
        GridLength cur = row ? ((RowDefinition)node).Height : ((ColumnDefinition)node).Width;
        if (!cur.IsAbsolute || Math.Abs(cur.Value - next.Value) > 0.05)
        {
            if (row) ((RowDefinition)node).Height = next;
            else ((ColumnDefinition)node).Width = next;
        }
    }

    private void ApplyUiScale(double factor, bool refresh = false)
    {
        if (!IsUiScalePreset(factor) || SkipUiScale() || _uiScaleBusy) return;
        if (!_uiScalePrepared) PrepareWindowUiScale();
        if (!_uiScaleReady || (!refresh && factor == _uiScaleFactor)) return;
        _uiScaleBusy = true;
        try
        {
            if (!refresh) CloseUiScaleNativePopups();
            _uiScaleFactor = factor;
            _uiScaleVisual = factor;
            win.Resources["RmtUiScale"] = factor;
            ApplyUiMetrics(factor);
            SyncChromeCaption();
            RefreshUiScalePopups();
        }
        finally { _uiScaleBusy = false; }
    }

    private void CaptureUiScaleNormalSize()
    {
        if (!_uiScaleReady || _uiScaleBusy || win == null || !win.IsLoaded || win.WindowState != WindowState.Normal) return;
        win.UpdateLayout();
        // 界面缩放不再改窗口尺寸，未缩放基准始终等于当前尺寸除以倍率。
        if (win.ActualWidth > 1) _uiScaleBaseWidth = win.ActualWidth / _uiScaleFactor;
        if (win.ActualHeight > 1) _uiScaleBaseHeight = win.ActualHeight / _uiScaleFactor;
    }

    private double GetUiBaseDimension(bool width)
    {
        CaptureUiScaleNormalSize();
        double baseline = width ? _uiScaleBaseWidth : _uiScaleBaseHeight;
        if (_uiScaleReady && baseline > 0) return baseline;
        if (win == null) return 0;
        double actual = width ? win.ActualWidth : win.ActualHeight;
        if (!(actual > 0)) actual = width ? win.Width : win.Height;
        return actual > 0 ? actual / _uiScaleFactor : 0;
    }

    private double GetUiVisualScale()
    {
        if (win == null) return 1;
        win.UpdateLayout();
        var root = win.Content as FrameworkElement;
        double actual = UiScaleElementVisualScale(root);
        return actual > 0 ? actual : _uiScaleVisual;
    }

    private static double UiScaleElementVisualScale(FrameworkElement element)
    {
        if (element == null) return double.NaN;
        var source = PresentationSource.FromVisual(element);
        var root = source == null ? null : source.RootVisual as Visual;
        if (root == null) return double.NaN;
        try
        {
            var transform = element.TransformToAncestor(root);
            Point origin = transform.Transform(new Point(0, 0));
            Point unit = transform.Transform(new Point(1, 0));
            return (unit - origin).Length;
        }
        catch { return double.NaN; }
    }

    // Popup HWNDs are outside the owner's visual tree. Scale their complete design surface
    // (padding, icons, borders and fonts), not just the inherited FontSize. Weak keys avoid
    // retaining closed dialogs, and original transforms prevent accumulation on reopening.
    private sealed class UiScalePopupState
    {
        public UiScalePopupState() { }
        internal Transform Original;
        internal WeakReference Owner;
    }
    private static bool _uiScalePopupHooks;
    private static readonly System.Runtime.CompilerServices.ConditionalWeakTable<FrameworkElement, UiScalePopupState>
        _uiScalePopups = new System.Runtime.CompilerServices.ConditionalWeakTable<FrameworkElement, UiScalePopupState>();
    private static readonly System.Collections.Generic.List<WeakReference> _uiScalePopupRoots = new System.Collections.Generic.List<WeakReference>();

    private static void EnsureUiScalePopupHooks()
    {
        if (_uiScalePopupHooks) return;
        _uiScalePopupHooks = true;
        // Unlike Loaded class handlers, these routed opening events are raised without
        // per-instance Loaded flags. Only disconnected surfaces need compensation:
        // Popup/ComboBox already inherit the font and control sizes of their owner window.
        EventManager.RegisterClassHandler(typeof(ToolTip), ToolTip.OpenedEvent,
            new RoutedEventHandler((sender, args) =>
            {
                var tip = (ToolTip)sender;
                ScaleUiPopup(tip);
                // 等 WPF 完成缩放和弹出定位，再按实际窗口边界避开阴影。
                tip.Dispatcher.BeginInvoke(System.Windows.Threading.DispatcherPriority.Render,
                    new Action(() => FitToolTipToWindow(tip)));
            }), true);
        EventManager.RegisterClassHandler(typeof(ContextMenu), ContextMenu.OpenedEvent,
            new RoutedEventHandler((sender, args) => ScaleUiPopup((ContextMenu)sender)), true);
    }

    // ToolTip 是独立 HWND。只移动越界的提示，不修改控件的 Placement 或下次打开的偏移。
    private static void FitToolTipToWindow(ToolTip tip)
    {
        if (!tip.IsOpen || tip.PlacementTarget == null) return;
        var owner = Window.GetWindow(tip.PlacementTarget);
        var popup = PresentationSource.FromVisual(tip) as HwndSource;
        if (owner == null || !owner.IsVisible || popup == null || popup.IsDisposed) return;
        RECT bounds, box;
        if (!GetWindowRect(new WindowInteropHelper(owner).Handle, out bounds)
            || !GetWindowRect(popup.Handle, out box)) return;
        // 窗口可能跨屏或部分移出桌面，保留 WPF 选择的显示器。
        var info = new MONITORINFO { cbSize = Marshal.SizeOf(typeof(MONITORINFO)) };
        if (!GetMonitorInfo(MonitorFromWindow(popup.Handle, 2), ref info)) return;
        int left = Math.Max(bounds.left, info.rcWork.left), right = Math.Min(bounds.right, info.rcWork.right);
        int top = Math.Max(bounds.top, info.rcWork.top), bottom = Math.Min(bounds.bottom, info.rcWork.bottom);
        int width = box.right - box.left, height = box.bottom - box.top;
        if (width <= 0 || height <= 0 || (box.left >= left && box.right <= right
            && box.top >= top && box.bottom <= bottom)) return;
        POINT cursor;
        if (!GetCursorPos(out cursor)) return;
        int gap = (int)Math.Ceiling(6 * popup.CompositionTarget.TransformToDevice.M11);
        int x = FitToolTipAxis(box.left, width, left, right, cursor.x, gap);
        int y = FitToolTipAxis(box.top, height, top, bottom, cursor.y, gap);
        if (x != box.left || y != box.top)
            SetWindowPos(popup.Handle, IntPtr.Zero, x, y, 0, 0, 0x0015); // 保留尺寸、层级和焦点
    }

    private static int FitToolTipAxis(int start, int size, int min, int max, int cursor, int gap)
    {
        // 长提示放不下时保留系统定位，不裁剪内容。
        if (size > max - min || (start >= min && start + size <= max)) return start;
        int inset = Math.Min(gap, (max - min - size) / 2);
        int preferred = start < min ? cursor + gap : cursor - gap - size;
        return Math.Max(min + inset, Math.Min(max - inset - size, preferred));
    }

    private static void ScaleUiPopup(FrameworkElement surface)
    {
        var tip = surface as ToolTip;
        var menu = surface as ContextMenu;
        FrameworkElement root = surface;
        FrameworkElement target = tip != null ? tip.PlacementTarget as FrameworkElement
            : menu != null ? menu.PlacementTarget as FrameworkElement : null;
        if (target == null) return;
        Window owner = Window.GetWindow(target);
        if (owner != null && (owner.AllowsTransparency
            || (owner.Resources["RmtSkipUiScale"] is bool && (bool)owner.Resources["RmtSkipUiScale"]))) return;
        double scale = 1;
        if (owner != null && owner.Resources["RmtUiScale"] is double && (double)owner.Resources["RmtUiScale"] > 0)
            scale = (double)owner.Resources["RmtUiScale"];
        if (!(scale > 0) || double.IsInfinity(scale)) return;
        var state = _uiScalePopups.GetOrCreateValue(root);
        if (state.Original == null)
        {
            state.Original = root.LayoutTransform;
            _uiScalePopupRoots.Add(new WeakReference(root));
        }
        state.Owner = new WeakReference(surface);
        var group = new TransformGroup();
        group.Children.Add(state.Original);
        group.Children.Add(new ScaleTransform(scale, scale));
        root.LayoutTransform = group;
        root.UpdateLayout();
    }

    private void CloseUiScaleNativePopups()
    {
        // Native Popup transforms are captured when opened. Dismiss transient drop-downs
        // on a preset change; the next opening gets WPF's new scale without double scaling.
        var popups = new System.Collections.Generic.List<Popup>();
        var combos = new System.Collections.Generic.List<ComboBox>();
        WalkVisualTree(win, element =>
        {
            var popup = element as Popup;
            var combo = element as ComboBox;
            if (popup != null) popups.Add(popup);
            if (combo != null) combos.Add(combo);
        });
        foreach (var combo in combos) if (combo.IsDropDownOpen) combo.SetCurrentValue(ComboBox.IsDropDownOpenProperty, false);
        foreach (var popup in popups) if (popup.IsOpen) popup.SetCurrentValue(Popup.IsOpenProperty, false);
    }

    private static void RefreshUiScalePopups()
    {
        for (int i = _uiScalePopupRoots.Count - 1; i >= 0; i--)
        {
            var root = _uiScalePopupRoots[i].Target as FrameworkElement;
            if (root == null) { _uiScalePopupRoots.RemoveAt(i); continue; }
            UiScalePopupState state;
            if (!root.IsVisible || !_uiScalePopups.TryGetValue(root, out state) || state.Owner == null) continue;
            var surface = state.Owner.Target as FrameworkElement;
            if (surface != null) ScaleUiPopup(surface);
        }
    }

    bool _windowStateBusy;

    private void PrepareMaximizedLayoutConstraints()
    {
        if (win == null) return;
        if (win.WindowState == WindowState.Maximized)
        {
            if (win.SizeToContent != SizeToContent.Manual)
                win.SizeToContent = SizeToContent.Manual;
            return;
        }
        // 必须放开 Max*，否则工作区上限会挡住真正最大化；多轮后更明显。
        // 固定尺寸窗只动 Max*，不要写 Left/Top/Size（会闪到左上角）。
        try
        {
            win.MaxWidth = double.PositiveInfinity;
            win.MaxHeight = double.PositiveInfinity;
        }
        catch { }
        if (win.SizeToContent == SizeToContent.Manual)
            return;
        if (!_maxSavedSizeToContentSet)
        {
            _maxSavedSizeToContent = win.SizeToContent;
            _maxSavedSizeToContentSet = true;
        }
        double left = win.Left, top = win.Top;
        double liveW = win.ActualWidth > 1 ? win.ActualWidth : win.Width;
        double liveH = win.ActualHeight > 1 ? win.ActualHeight : win.Height;
        win.SizeToContent = SizeToContent.Manual;
        if (liveW > 1) win.Width = liveW;
        if (liveH > 1) win.Height = liveH;
        if (!double.IsNaN(left)) win.Left = left;
        if (!double.IsNaN(top)) win.Top = top;
    }

    private void RestoreMaximizedLayoutConstraints()
    {
        if (win == null || !_maxSavedSizeToContentSet) return;
        try
        {
            SizeToContent saved = _maxSavedSizeToContent;
            win.SizeToContent = saved;
            if (saved == SizeToContent.Height || saved == SizeToContent.WidthAndHeight)
                win.Height = double.NaN;
        }
        catch { }
        _maxSavedSizeToContentSet = false;
    }

    private bool IsWindowMaximized()
    {
        if (win == null) return false;
        if (win.WindowState == WindowState.Maximized) return true;
        try
        {
            IntPtr hwnd = new WindowInteropHelper(win).Handle;
            return hwnd != IntPtr.Zero && IsZoomed(hwnd);
        }
        catch { return false; }
    }

    // 同步改 WindowState（用 IsZoomed 判状态）。Post SC_* 连点会排队乱序，多轮后假最大化。
    private void ToggleMaximized()
    {
        if (win == null || _windowStateBusy) return;
        _windowStateBusy = true;
        try
        {
            if (IsWindowMaximized())
            {
                win.WindowState = WindowState.Normal;
            }
            else
            {
                PrepareMaximizedLayoutConstraints();
                win.WindowState = WindowState.Maximized;
            }
            SyncChromeCaption();
        }
        finally { _windowStateBusy = false; }
    }

    private void ApplyRequestedWindowState(string state)
    {
        if (win == null || string.IsNullOrEmpty(state) || _windowStateBusy) return;
        if (state.Equals("Maximized", StringComparison.OrdinalIgnoreCase))
        {
            if (IsWindowMaximized())
            {
                PrepareMaximizedLayoutConstraints();
                SyncChromeCaption();
                return;
            }
            _windowStateBusy = true;
            try
            {
                PrepareMaximizedLayoutConstraints();
                win.WindowState = WindowState.Maximized;
                SyncChromeCaption();
            }
            finally { _windowStateBusy = false; }
            return;
        }
        if (state.Equals("Minimized", StringComparison.OrdinalIgnoreCase))
        {
            win.WindowState = WindowState.Minimized;
            return;
        }
        if (IsWindowMaximized())
        {
            _windowStateBusy = true;
            try { win.WindowState = WindowState.Normal; }
            finally { _windowStateBusy = false; }
        }
        else
            win.WindowState = WindowState.Normal;
        SyncChromeCaption();
    }

    private void OnWindowStateChanged()
    {
        if (win == null || win.WindowState == WindowState.Minimized) return;
        // 最大化时 SizeToContent 被改成 Manual 才铺满工作区，退回普通态要还原。
        if (win.WindowState != WindowState.Maximized)
            RestoreMaximizedLayoutConstraints();
        win.Dispatcher.BeginInvoke(System.Windows.Threading.DispatcherPriority.Render, new Action(() =>
        {
            if (win == null || win.WindowState == WindowState.Minimized) return;
            SyncChromeCaption();
        }));
    }

    // 标题栏热区是窗口 DIP，不随界面缩放走动，且 WPF 判定的范围是
    // 「ResizeBorderThickness.Top + CaptionHeight」两段合起来（WindowChromeWorker._HitTestNca）。
    // 所以 CaptionHeight 要按「视觉标题栏高度 × 缩放比 − 顶部缩放边框」换算：
    // 少了会把缩放边框算漏，热区越过标题栏压到页签条上，那一段点不动、也不出悬停高亮。
    private void SyncChromeCaption()
    {
        if (win == null) return;
        try
        {
            var chrome = System.Windows.Shell.WindowChrome.GetWindowChrome(win);
            if (chrome == null) return;
            if (_chromeCaptionDesign < 0) _chromeCaptionDesign = chrome.CaptionHeight;
            if (!(_chromeCaptionDesign > 0)) return;
            double scale = _uiScaleReady ? _uiScaleFactor : 1;
            if (!(scale > 0)) return;
            if (Math.Abs(scale - 1) < 0.001)
            {
                if (Math.Abs(chrome.CaptionHeight - _chromeCaptionDesign) > 0.5)
                    chrome.CaptionHeight = _chromeCaptionDesign;
                return;
            }
            double target = Math.Round(_chromeCaptionDesign * scale - chrome.ResizeBorderThickness.Top, 2);
            if (target < 0) target = 0;
            if (Math.Abs(chrome.CaptionHeight - target) > 0.5)
                chrome.CaptionHeight = target;
        }
        catch { }
    }

    private void ShowEngineWindow(Window win, bool isDaemon, bool startHidden = false)
    {
        PrepareCaption();
        PrepareWindowUiScale();
        // Set the final app identity before the first Show registers a taskbar button.
        RmtTaskbarIdentity.Apply(win);
        // Capture the opening monitor before Show changes the foreground window.
        IntPtr openingOwner = new WindowInteropHelper(win).Owner;
        IntPtr openingMonitor = MonitorFromWindow(openingOwner != IntPtr.Zero ? openingOwner : GetForegroundWindow(), 2);
        // 布局完成后固定 Left/Top 为 Manual：最大化时若仍是 CenterScreen+NaN，会先闪到左上角。
        Action placeEditor = () => { CenterEditor(openingMonitor); SealWindowPosition(); FitOpeningDialog(); };
        Action panelRevealed = () =>
        {
            if (true.Equals(win.Resources["RmtMainFirstFrame"]))
                SendToAhkAsync("EVENT|" + winId + "|Window|MainWindowReady|\n");
            if (true.Equals(win.Resources["RmtMacroEditor"]))
            {
                SendToAhkAsync("EVENT|" + winId + "|Window|MacroEditorReady|\n");
                StartCardPrefetch(win.FindName("MacroTree") as ListBox);
                if (openingTreeFocus != null)
                    win.Dispatcher.BeginInvoke(new Action(() => FocusOpeningTree(null,EventArgs.Empty)),
                        System.Windows.Threading.DispatcherPriority.Background);
            }
            if (win.Resources["RmtPanelPositionPending"] is bool && (bool)win.Resources["RmtPanelPositionPending"])
                SendToAhkAsync("EVENT|" + winId + "|Window|PanelPositionReady|"
                    + BridgeUtil.LengthPrefix(new WindowInteropHelper(win).Handle.ToInt64().ToString()) + "\n");
        };
        try
        {
            firstFrame = new RmtFirstFrame(win, waitForInitialUpdates, startHidden, placeEditor, panelRevealed);
            PlacePanelScreenPosition();
            ApplyTaskbarExStyle(win);
            if (startHidden) win.ShowActivated = false;
            if (isDaemon)
            {
                win.Show();
                if (startHidden)
                    ShowWindow(new WindowInteropHelper(win).Handle, 0);
            }
            else
            {
                win.ShowDialog();
            }
        }
        catch (System.ComponentModel.Win32Exception)
        {
            try { new WindowInteropHelper(win).Owner = IntPtr.Zero; } catch { }
            if (win.Resources.Contains("OriginalNativeOwner"))
                win.Resources.Remove("OriginalNativeOwner");
            if (firstFrame == null)
                firstFrame = new RmtFirstFrame(win, waitForInitialUpdates, startHidden, placeEditor, panelRevealed);
            PlacePanelScreenPosition();
            if (isDaemon)
            {
                ApplyTaskbarExStyle(win);
                if (startHidden)
                    win.ShowActivated = false;
                win.Show();
                if (startHidden)
                    ShowWindow(new WindowInteropHelper(win).Handle, 0);
            }
            else
            {
                win.ShowDialog();
            }
        }
    }

    // 初始化数据和界面缩放落定后补足表单宽度。
    // 只处理指令窗口；不接管后续拖边、缩放或内容区自身的横向滚动。
    private void FitCommandEditorWidth()
    {
        if (win.FindName("CmdEditorTitle") == null) return;
        var root = win.Content as FrameworkElement;
        if (root == null) return;
        var bodyScroll = win.FindName("CmdEditorBodyScroll") as ScrollViewer;
        for (int pass = 0; pass < 3; pass++)
        {
            win.UpdateLayout();
            double overflow = 0;
            if (bodyScroll != null && bodyScroll.IsVisible)
                overflow = Math.Max(0, bodyScroll.ExtentWidth - bodyScroll.ViewportWidth);
            Action<DependencyObject> inspect = node =>
            {
                var grid = node as Grid;
                if (grid == null || !grid.IsVisible || grid.ActualWidth <= 0) return;
                // 内层滚动区/键盘 Viewbox 有自己的适配逻辑，不按其内容撑大窗口。
                for (DependencyObject parent = LogicalTreeHelper.GetParent(grid);
                    parent != null && parent != win; parent = LogicalTreeHelper.GetParent(parent))
                    if (parent is ScrollViewer || parent is Viewbox) return;
                // 无正文 ScrollViewer 的专用布局也要容纳缩放后的固定列。
                // 读取排版后的列宽，沿用引擎对固定列、Auto 与 * 列的实际缩放规则。
                double columns = 0;
                foreach (var column in grid.ColumnDefinitions) columns += column.ActualWidth;
                // Grid 可按固定列排得比父级分配的槽位更宽，不能只看 ActualWidth。
                Rect slot = System.Windows.Controls.Primitives.LayoutInformation.GetLayoutSlot(grid);
                double available = Math.Min(grid.ActualWidth,
                    Math.Max(0, slot.Width - grid.Margin.Left - grid.Margin.Right));
                overflow = Math.Max(overflow, columns - available);
            };
            inspect(root);
            WalkLogicalTree(root, inspect);
            if (overflow <= 0.1) break;
            // 向上取整并留 1 DIP 余量，避免不同 DPI 的像素取整重新触发滚动条。
            double next = Math.Min(win.MaxWidth, Math.Ceiling(win.ActualWidth + overflow) + 1);
            if (next <= win.ActualWidth + 0.1) break;
            // Height 自动适高时，WPF 会在尺寸通知中回写旧宽度；暂切 Manual 再恢复。
            SizeToContent sizing = win.SizeToContent;
            win.SizeToContent = SizeToContent.Manual;
            win.Width = next;
            win.UpdateLayout();
            win.SizeToContent = sizing;
        }
        win.UpdateLayout();
    }

    private void CenterEditor(IntPtr monitor)
    {
        if (win.WindowState != WindowState.Normal
            || (win.FindName("MacroEditorTitle") == null && win.FindName("CmdEditorTitle") == null)
            || win.WindowStartupLocation != WindowStartupLocation.CenterScreen) return;
        var source = PresentationSource.FromVisual(win);
        if (source == null || source.CompositionTarget == null) return;
        MONITORINFO info = new MONITORINFO();
        info.cbSize = Marshal.SizeOf(typeof(MONITORINFO));
        if (!GetMonitorInfo(monitor, ref info)) return;
        Matrix dpi = source.CompositionTarget.TransformToDevice;
        double width = (info.rcWork.right - info.rcWork.left) / dpi.M11;
        double height = (info.rcWork.bottom - info.rcWork.top) / dpi.M22;
        // Final UI/font scaling has settled. Keep the whole window inside the work area.
        win.MinWidth = Math.Min(win.MinWidth, width);
        win.MinHeight = Math.Min(win.MinHeight, height);
        win.MaxWidth = Math.Min(win.MaxWidth, width);
        win.MaxHeight = Math.Min(win.MaxHeight, height);
        FitCommandEditorWidth();
        // HWND 的 ActualWidth 可能仍是上一轮尺寸，不能把刚补足的 Width 写回旧值。
        double openingWidth = Math.Min(
            win.SizeToContent == SizeToContent.Manual || win.SizeToContent == SizeToContent.Height
                ? win.Width : win.ActualWidth, width);
        // 先写位置再改尺寸：Left/Top 仍是 NaN 时先改宽高会落到 (0,0)。
        double left = info.rcWork.left / dpi.M11 + Math.Max(0, (width - openingWidth) / 2);
        double top = info.rcWork.top / dpi.M22 + Math.Max(0, (height - Math.Min(win.ActualHeight, height)) / 2);
        win.Left = left;
        win.Top = top;
        win.WindowStartupLocation = WindowStartupLocation.Manual;
        // Browser actions show different rows. Preserve SizeToContent so switching actions
        // can still change the height after the initial placement has completed.
        if (win.SizeToContent == SizeToContent.Manual || win.SizeToContent == SizeToContent.Height)
            win.Width = openingWidth;
        if (win.SizeToContent == SizeToContent.Manual || win.SizeToContent == SizeToContent.Width)
            win.Height = Math.Min(win.ActualHeight, height);
    }

    // 布局完成后把 HWND 当前位置写进 WPF Left/Top 并改 Manual，避免最大化 restore 变成 (0,0)。
    // 首帧填充完成后才知道 SizeToContent 的实际高度和所在屏幕的 DPI。
    // 这里只调整初始布局，保留用户之后拖动、拉伸和最大化的能力。
    private void FitOpeningDialog()
    {
        if (!customCaption || win.WindowState != WindowState.Normal
            || true.Equals(win.Resources["RmtMainFirstFrame"])
            || true.Equals(win.Resources["RmtPanelPositionPending"])
            || win.FindName("MacroEditorTitle") != null || win.FindName("CmdEditorTitle") != null) return;
        var root = win.Content as FrameworkElement;
        if (root == null || win.ActualWidth <= 0 || win.ActualHeight <= 0) return;

        Rect area = UiScaleWorkArea();
        double availableW = Math.Max(1, Math.Min(win.MaxWidth, area.Width - 24));
        double availableH = Math.Max(1, Math.Min(win.MaxHeight, area.Height - 24));
        double w = win.ActualWidth, h = win.ActualHeight;
        // 通用消息框、免责声明和网络说明已自行按工作区换行，避免重复放大。
        bool responsive = !win.AllowsTransparency && true.Equals(win.Resources["RmtXamlCaptionOnly"]);
        bool fixedLayout = !responsive && !_uiScaleFluid && !true.Equals(win.Resources["RmtPreserveWindowSize"]);
        if (!responsive)
        {
            // WPF 在 Loaded 时可能已将 Width/Height 限制在 MaxWidth/MaxHeight 内。
            double growth = fixedLayout && win.SizeToContent == SizeToContent.Manual ? Math.Max(1, _uiScaleFactor) : 1;
            if (_uiScaleBaseWidth > 0) w = Math.Max(w, _uiScaleBaseWidth * growth);
            if ((win.SizeToContent & SizeToContent.Height) != 0)
            {
                root.Measure(new Size(w, double.PositiveInfinity));
                h = Math.Max(h, root.DesiredSize.Height);
            }
            else if (_uiScaleBaseHeight > 0) h = Math.Max(h, _uiScaleBaseHeight * growth);
        }
        // 固定表单内可能还有绝对坐标或固定列宽。只缩窗口会把右侧和底部控件裁掉。
        double fit = Math.Min(1, Math.Min(availableW / w, availableH / h));
        if (fit < 1 && !responsive)
        {
            var group = new TransformGroup();
            if (!root.LayoutTransform.Value.IsIdentity) group.Children.Add(root.LayoutTransform);
            group.Children.Add(new ScaleTransform(fit, fit));
            root.LayoutTransform = group;
            w *= fit;
            h *= fit;
        }
        w = Math.Min(availableW, Math.Ceiling(w));
        h = Math.Min(availableH, Math.Ceiling(h));
        win.MinWidth = Math.Min(win.MinWidth, w);
        win.MinHeight = Math.Min(win.MinHeight, h);
        double x = win.Left + (win.ActualWidth - w) / 2;
        double y = win.Top + (win.ActualHeight - h) / 2;
        if ((win.SizeToContent & SizeToContent.Width) == 0 && Math.Abs(win.ActualWidth - w) >= 1) win.Width = w;
        if ((win.SizeToContent & SizeToContent.Height) == 0 && Math.Abs(win.ActualHeight - h) >= 1) win.Height = h;
        win.Left = Math.Max(area.Left, Math.Min(x, area.Right - w));
        win.Top = Math.Max(area.Top, Math.Min(y, area.Bottom - h));
    }

    private void SealWindowPosition()
    {
        if (win == null || win.WindowState != WindowState.Normal) return;
        try
        {
            IntPtr hwnd = new WindowInteropHelper(win).Handle;
            RECT rc;
            if (hwnd == IntPtr.Zero || !GetWindowRect(hwnd, out rc)) return;
            var src = PresentationSource.FromVisual(win);
            if (src == null || src.CompositionTarget == null) return;
            Point dip = src.CompositionTarget.TransformFromDevice.Transform(new Point(rc.left, rc.top));
            win.Left = dip.X;
            win.Top = dip.Y;
            win.WindowStartupLocation = WindowStartupLocation.Manual;
        }
        catch { }
    }

    // 有属主的窗口默认不占任务栏位。RMT 要「压在主窗口上方 + 自己有一个任务栏按钮」，
    // 所以补 WS_EX_APPWINDOW。关键是得在 Show 之前打上：以前是在窗口已经显示后由 AHK 补位，
    // 还得靠 hide/show 逼任务栏重新登记 —— 那两步一次 125ms，且会让已显示的窗口闪一下。
    private static void ApplyTaskbarExStyle(Window win)
    {
        try
        {
            if (win == null || !win.ShowInTaskbar)
                return;   // ShowInTaskbar=False 的弹窗本来就不该有任务栏按钮
            var helper = new System.Windows.Interop.WindowInteropHelper(win);
            IntPtr h = helper.Handle;
            if (h == IntPtr.Zero)
                return;   // 没提前建句柄的窗口不在这里动样式，交回 AHK 侧兜底
            int ex = GetWindowLong(h, -20);
            if ((ex & 0x40000) == 0)                        // WS_EX_APPWINDOW
                SetWindowLong(h, -20, new IntPtr(ex | 0x40000));
        }
        catch { }
    }

    private void InheritWindowIconAndTitle(Window win, string ownerHwndStr)
    {
        try
        {
            if (string.IsNullOrEmpty(win.Title))
            {
                string extractedTitle = null;
                var dragArea = win.FindName("DragArea") as FrameworkElement;
                if (dragArea != null)
                {
                    WalkLogicalOrVisualTree(dragArea, (DependencyObject d) =>
                    {
                        if (extractedTitle != null) return;
                        if (d is TextBlock)
                        {
                            var tb = (TextBlock)d;
                            if (!string.IsNullOrEmpty(tb.Text))
                            {
                                extractedTitle = tb.Text;
                            }
                        }
                    });
                }
                if (string.IsNullOrEmpty(extractedTitle))
                {
                    WalkLogicalOrVisualTree(win, (DependencyObject d) =>
                    {
                        if (extractedTitle != null) return;
                        if (d is TextBlock)
                        {
                            var tb = (TextBlock)d;
                            if (tb.Name == "TitleText" || tb.Name == "WindowTitle" || tb.Name == "HeaderTitle" || tb.Name == "DialogTitle")
                            {
                                extractedTitle = tb.Text;
                            }
                        }
                    });
                }

                if (!string.IsNullOrEmpty(extractedTitle))
                {
                    win.Title = extractedTitle;
                }
                else if (ownerHwndStr != "0")
                {
                    try
                    {
                        IntPtr oHwnd = new IntPtr(long.Parse(ownerHwndStr));
                        if (oHwnd != IntPtr.Zero)
                        {
                            StringBuilder sb = new StringBuilder(256);
                            GetWindowText(oHwnd, sb, sb.Capacity);
                            if (sb.Length > 0)
                            {
                                win.Title = sb.ToString();
                            }
                        }
                    }
                    catch { }
                }
            }

            if (win.Icon == null)
            {
                IntPtr hIcon = IntPtr.Zero;

                if (ownerHwndStr != "0")
                {
                    try
                    {
                        IntPtr oHwnd = new IntPtr(long.Parse(ownerHwndStr));
                        if (oHwnd != IntPtr.Zero)
                        {
                            hIcon = SendMessage(oHwnd, 0x007F /* WM_GETICON */, new IntPtr(1 /* ICON_BIG */), IntPtr.Zero);
                            if (hIcon == IntPtr.Zero)
                            {
                                hIcon = SendMessage(oHwnd, 0x007F /* WM_GETICON */, new IntPtr(0 /* ICON_SMALL */), IntPtr.Zero);
                            }
                            if (hIcon == IntPtr.Zero)
                            {
                                hIcon = GetClassLongPtr(oHwnd, -14 /* GCLP_HICON */);
                            }
                            if (hIcon == IntPtr.Zero)
                            {
                                hIcon = GetClassLongPtr(oHwnd, -34 /* GCLP_HICONSM */);
                            }
                        }
                    }
                    catch { }
                }

                if (hIcon == IntPtr.Zero)
                {
                    try
                    {
                        var proc = System.Diagnostics.Process.GetCurrentProcess();
                        IntPtr mainHwnd = proc.MainWindowHandle;
                        if (mainHwnd != IntPtr.Zero)
                        {
                            hIcon = SendMessage(mainHwnd, 0x007F /* WM_GETICON */, new IntPtr(1 /* ICON_BIG */), IntPtr.Zero);
                            if (hIcon == IntPtr.Zero)
                            {
                                hIcon = GetClassLongPtr(mainHwnd, -14 /* GCLP_HICON */);
                            }
                        }
                        if (hIcon == IntPtr.Zero)
                        {
                            string exePath = proc.MainModule.FileName;
                            IntPtr[] largeIcons = new IntPtr[1] { IntPtr.Zero };
                            uint extracted = ExtractIconEx(exePath, 0, largeIcons, null, 1);
                            if (extracted > 0 && largeIcons[0] != IntPtr.Zero)
                            {
                                hIcon = largeIcons[0];
                            }
                        }
                    }
                    catch { }
                }

                if (hIcon != IntPtr.Zero)
                {
                    win.Icon = System.Windows.Interop.Imaging.CreateBitmapSourceFromHIcon(
                        hIcon,
                        System.Windows.Int32Rect.Empty,
                        System.Windows.Media.Imaging.BitmapSizeOptions.FromEmptyOptions()
                    );
                }
            }
        }
        catch { }
    }


    // 写入相同的窗口资源也会使整个窗口的 DynamicResource 重新求值。
    // 位置变化时通常无需改圆角，保留资源对象可避免逐帧使内容失效。
    private static void SetWindowResourceIfChanged(Window window, object key, object value)
    {
        if (!window.Resources.Contains(key) || !SameResourceValue(window.Resources[key], value))
            window.Resources[key] = value;
    }

    private void UpdateSnapState(Window win)
    {
        if (win.AllowsTransparency)
        {
            var btnMaximizeTxt2 = win.FindName("BtnMaximizeTxt") as TextBlock;
            if (btnMaximizeTxt2 != null)
            {
                btnMaximizeTxt2.Text = win.WindowState == WindowState.Maximized ? "\uE923" : "\uE922";
            }
            try { RmtWindowFrame.Sync(win); } catch { }
            ScheduleSystemShadow();
            return;
        }

        CornerRadius baseRad = new CornerRadius(0);
        if (win.Resources.Contains("PanelRadius"))
        {
            baseRad = (CornerRadius)win.Resources["PanelRadius"];
        }
        else if (win.Resources.Contains("BaseWindowRadius"))
        {
            baseRad = (CornerRadius)win.Resources["BaseWindowRadius"];
        }
        bool wantsRound = baseRad.TopLeft > 0;

        bool isSnappedOrMax = win.WindowState == WindowState.Maximized;
        if (!isSnappedOrMax)
        {
            var workArea = System.Windows.SystemParameters.WorkArea;
            isSnappedOrMax = (win.Top <= workArea.Top && win.Height >= workArea.Height) ||
                                (win.Left <= workArea.Left && win.Width >= workArea.Width);
        }

        int cornerPref = wantsRound ? 2 : 1; // 1 = DoNotRound, 2 = Round
        int hr = -1;
        try
        {
            IntPtr hwnd = new WindowInteropHelper(win).Handle;
            if (hwnd != IntPtr.Zero)
            {
                hr = DwmSetWindowAttribute(hwnd, 33, ref cornerPref, 4);
            }
        }
        catch { }
        // On Windows 11, if DwmSetWindowAttribute(33) succeeds, DWM rounds the physical window to exactly the requested radius.
        // On Windows 10, it fails, and the physical window remains square (0px).
        double actualRadius = (!isSnappedOrMax && wantsRound && hr == 0) ? baseRad.TopLeft : 0;

        SetWindowResourceIfChanged(win, "WindowRadius", new CornerRadius(actualRadius));
        SetWindowResourceIfChanged(win, "CloseBtnRadius", new CornerRadius(0, actualRadius, 0, 0));
        if (win.Resources.Contains("PanelRadius"))
        {
            SetWindowResourceIfChanged(win, "PanelRadius", new CornerRadius(actualRadius));
        }

        var chrome = System.Windows.Shell.WindowChrome.GetWindowChrome(win);
        if (chrome != null)
        {
            // Win10 默认给系统标题按钮留空位，自定义按钮会时有时无地被盖住
            chrome.UseAeroCaptionButtons = false;
            if (win.Resources.Contains("PanelRadius"))
            {
                chrome.CornerRadius = (CornerRadius)win.Resources["PanelRadius"];
            }
            else
            {
                chrome.CornerRadius = (CornerRadius)win.Resources["WindowRadius"];
            }
        }

        if (Application.Current != null && !win.Title.StartsWith("Developer Tools - "))
        {
            AhkWpfEngine.SetAppResource("WindowRadius", win.Resources["WindowRadius"]);
            AhkWpfEngine.SetAppResource("CloseBtnRadius", win.Resources["CloseBtnRadius"]);
        }

        var btnMaximizeTxt = win.FindName("BtnMaximizeTxt") as TextBlock;
        if (btnMaximizeTxt != null)
        {
            btnMaximizeTxt.Text = win.WindowState == WindowState.Maximized ? "\uE923" : "\uE922";
        }
        try { RmtWindowFrame.Sync(win); } catch { }
        ScheduleSystemShadow();
    }

    // 尾触发防抖（50ms）：最大化/拖边期间 Size/Location 连打时只在停稳后刷一次圆角/阴影/热区。
    void ScheduleSnapState(bool withChrome)
    {
        if (win == null) return;
        if (withChrome) _snapStateNeedChrome = true;
        if (_snapStateTimer == null)
        {
            _snapStateTimer = new System.Windows.Threading.DispatcherTimer(
                System.Windows.Threading.DispatcherPriority.Background);
            _snapStateTimer.Interval = TimeSpan.FromMilliseconds(50);
            _snapStateTimer.Tick += (s, e) =>
            {
                _snapStateTimer.Stop();
                bool chrome = _snapStateNeedChrome;
                _snapStateNeedChrome = false;
                if (win == null) return;
                UpdateSnapState(win);
                if (!chrome) return;
                SyncChromeCaption();
                RmtTabRowLines.Scan(win);
            };
        }
        _snapStateTimer.Stop();
        _snapStateTimer.Start();
    }

    // 边框和阴影由 RmtWindowFrame 画。系统阴影在直角窗口上会裁掉底边，
    // Win10 上很多机器整圈都没有，所以不靠 DWM。
    void ScheduleSystemShadow(bool afterLayout = false)
    {
        if (_systemShadowPosted || win == null)
            return;
        IntPtr hwnd = IntPtr.Zero;
        try { hwnd = new WindowInteropHelper(win).Handle; } catch { }
        if (SystemShadowKey(win, hwnd) == _systemShadowSig)
            return;
        _systemShadowPosted = true;
        var priority = afterLayout
            ? System.Windows.Threading.DispatcherPriority.ContextIdle
            : System.Windows.Threading.DispatcherPriority.Render;
        win.Dispatcher.BeginInvoke(new Action(() =>
        {
            _systemShadowPosted = false;
            if (win == null)
                return;
            ApplySystemShadow(win);
        }), priority);
    }

    string SystemShadowKey(Window window, IntPtr hwnd)
    {
        int w = 0, h = 0;
        RECT wr;
        if (hwnd != IntPtr.Zero && GetWindowRect(hwnd, out wr))
        {
            w = wr.right - wr.left;
            h = wr.bottom - wr.top;
        }
        int radius = 0;
        try
        {
            if (window.Resources.Contains("WindowRadius"))
                radius = (int)Math.Round(((CornerRadius)window.Resources["WindowRadius"]).TopLeft);
        }
        catch { }
        bool enabled = true;
        try
        {
            if (window.Resources.Contains("GlassFrameThicknessVal"))
                enabled = Math.Abs((double)window.Resources["GlassFrameThicknessVal"]) > 0.001;
        }
        catch { }
        return (enabled ? "1" : "0") + ":" + (window.WindowState == WindowState.Maximized ? "M" : "N")
            + ":" + w + "x" + h + ":" + radius;
    }

    void ApplySystemShadow(Window window)
    {
        if (window == null)
            return;
        try { RmtWindowFrame.Sync(window); } catch { }
        IntPtr hwnd = IntPtr.Zero;
        try { hwnd = new WindowInteropHelper(window).Handle; } catch { }
        if (hwnd != IntPtr.Zero)
            _systemShadowSig = SystemShadowKey(window, hwnd);
        if (window.AllowsTransparency || hwnd == IntPtr.Zero)
            return;
        if (RmtWindowFrame.Wants(window))
        {
            try { RmtWindowFrame.DisableSystemShadow(hwnd); } catch { }
            var chrome = System.Windows.Shell.WindowChrome.GetWindowChrome(window);
            if (chrome != null)
            {
                var g = chrome.GlassFrameThickness;
                if (g.Left != 0 || g.Top != 0 || g.Right != 0 || g.Bottom != 0)
                    chrome.GlassFrameThickness = new Thickness(0);
            }
        }
    }

    private static readonly System.Collections.Generic.Dictionary<string, AhkWpfEngine> _activeEngines =
        new System.Collections.Generic.Dictionary<string, AhkWpfEngine>();

    public static AhkWpfEngine GetEngine(string id)
    {
        lock (_activeEngines)
        {
            AhkWpfEngine eng;
            _activeEngines.TryGetValue(id, out eng);
            return eng;
        }
    }

}


[ComVisible(true)]
public class AhkInProcessBootstrapper
{
    static AhkInProcessBootstrapper()
    {
        AppDomain.CurrentDomain.AssemblyResolve += ResolveAssembly;
    }
    public AhkInProcessBootstrapper() { }
    private static System.Reflection.Assembly ResolveAssembly(object sender, ResolveEventArgs args)
    {
        try {
            string folder = "";
            string asmLoc = System.Reflection.Assembly.GetExecutingAssembly().Location;
            if (!string.IsNullOrEmpty(asmLoc))
                folder = System.IO.Path.GetDirectoryName(asmLoc);
            string name = new System.Reflection.AssemblyName(args.Name).Name;
            string assemblyPath = System.IO.Path.Combine(folder, name + ".dll");
            if (System.IO.File.Exists(assemblyPath)) {
                return System.Reflection.Assembly.LoadFrom(assemblyPath);
            }
        } catch { }
        return null;
    }
}
