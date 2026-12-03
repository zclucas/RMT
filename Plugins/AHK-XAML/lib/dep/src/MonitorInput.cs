using System;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Input;
using System.Windows.Interop;
using System.Windows.Threading;

public partial class AhkWpfEngine
{
    private DispatcherTimer monitorInputTimer;

    [DllImport("user32.dll", EntryPoint = "GetAsyncKeyState")]
    private static extern short MonitorGetAsyncKeyState(int key);

    [DllImport("user32.dll", EntryPoint = "GetCapture")]
    private static extern IntPtr MonitorGetCapture();

    private void InstallMonitorContentPassThrough()
    {
        var body = FindControlByPath("MonitorBody") as FrameworkElement;
        if (body == null || !Equals(body.Tag, "RmtContentPassThrough") || monitorInputTimer != null)
            return;
        win.Cursor = Cursors.Arrow;
        win.ForceCursor = true;
        win.PreviewMouseWheel += (s, e) => { e.Handled = true; };
        // Layered-window transparency also passes input to other processes.
        // Keep title buttons and resize edges interactive without an AHK/IPC loop.
        monitorInputTimer = new DispatcherTimer(DispatcherPriority.Input);
        monitorInputTimer.Interval = TimeSpan.FromMilliseconds(16);
        monitorInputTimer.Tick += (s, e) => UpdateMonitorContentPassThrough(body);
        win.Closed += (s, e) => {
            monitorInputTimer.Stop();
            monitorInputTimer = null;
        };
        UpdateMonitorContentPassThrough(body);
        monitorInputTimer.Start();
    }

    private bool MonitorContentContains(FrameworkElement body, Point screen)
    {
        Point local = body.PointFromScreen(screen);
        Point client = win.PointFromScreen(screen);
        // Use the window's WPF coordinate conversion for per-monitor DPI and UI scale.
        return local.X >= 0 && local.Y >= 0 && local.X < body.ActualWidth && local.Y < body.ActualHeight
            && client.X > 8 && client.X < win.ActualWidth - 8 && client.Y < win.ActualHeight - 8;
    }

    private void UpdateMonitorContentPassThrough(FrameworkElement body)
    {
        if (win == null || !win.IsVisible)
            return;
        POINT cursor;
        if (!GetCursorPos(out cursor))
            return;
        bool dragging = MonitorGetAsyncKeyState(1) < 0 && (win.IsMouseCaptureWithin
            || MonitorGetCapture() == new WindowInteropHelper(win).Handle);
        ApplyMonitorPointerState(body, new Point(cursor.x, cursor.y), dragging);
    }

    private void ApplyMonitorPointerState(FrameworkElement body, Point screen, bool dragging)
    {
        IntPtr hwnd = new WindowInteropHelper(win).Handle;
        int ex = GetWindowLong(hwnd, -20);
        // Do not release a title drag or resize while the mouse button is held.
        if ((ex & 0x20) == 0 && dragging)
            return;
        bool pass = MonitorContentContains(body, screen);
        int wanted = pass ? ex | 0x20 : ex & ~0x20;
        if (ex != wanted)
            SetWindowLong(hwnd, -20, new IntPtr(wanted));
    }
}
