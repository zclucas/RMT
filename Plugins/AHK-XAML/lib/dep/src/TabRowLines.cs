using System;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Documents;
using System.Windows.Media;
using System.Windows.Shell;
using System.Windows.Threading;

// 换行页签每行补一条通栏横线。最后一行由页签条外框的底边收口，不再叠一条。
public static class RmtTabRowLines
{
    static bool _hooked;

    public static void Ensure()
    {
        if (_hooked) return;
        _hooked = true;
        EventManager.RegisterClassHandler(typeof(TabControl), FrameworkElement.LoadedEvent,
            new RoutedEventHandler(OnTabLoaded), false);
    }

    static void OnTabLoaded(object sender, RoutedEventArgs e)
    {
        var tabs = sender as TabControl;
        if (tabs == null || !ReferenceEquals(e.OriginalSource, tabs)) return;
        if (Attach(tabs)) return;
        tabs.Dispatcher.BeginInvoke(new Action(() => Attach(tabs)), DispatcherPriority.ContextIdle);
    }

    static bool Attach(TabControl tabs)
    {
        var panel = FindWrapHost(tabs);
        if (panel == null) return false;
        var layer = AdornerLayer.GetAdornerLayer(panel);
        if (layer == null) return false;
        var existing = layer.GetAdorners(panel);
        if (existing != null)
        {
            foreach (var adorner in existing)
                if (adorner is RmtTabRowAdorner) return true;
        }
        layer.Add(new RmtTabRowAdorner(panel));
        return true;
    }

    static WrapPanel FindWrapHost(DependencyObject root)
    {
        int count = VisualTreeHelper.GetChildrenCount(root);
        for (int i = 0; i < count; i++)
        {
            var child = VisualTreeHelper.GetChild(root, i);
            if (child is ContentPresenter) continue;
            var wrap = child as WrapPanel;
            if (wrap != null && wrap.IsItemsHost)
            {
                var parent = VisualTreeHelper.GetParent(wrap) as IInputElement;
                if (parent != null && WindowChrome.GetIsHitTestVisibleInChrome(parent))
                    return wrap;
            }
            var found = FindWrapHost(child);
            if (found != null) return found;
        }
        return null;
    }
}

sealed class RmtTabRowAdorner : Adorner
{
    readonly WrapPanel _panel;

    public RmtTabRowAdorner(WrapPanel panel) : base(panel)
    {
        _panel = panel;
        IsHitTestVisible = false;
        SnapsToDevicePixels = true;
        _panel.SizeChanged += (s, e) => InvalidateVisual();
        Dispatcher.BeginInvoke(new Action(InvalidateVisual), DispatcherPriority.Render);
    }

    protected override void OnRender(DrawingContext dc)
    {
        double width = _panel.ActualWidth;
        double height = _panel.ActualHeight;
        if (width < 1 || height < 1 || _panel.Children.Count == 0) return;
        var brush = _panel.TryFindResource("OutlineStroke") as Brush;
        if (brush == null) brush = _panel.TryFindResource("ControlBorder") as Brush;
        if (brush == null) return;
        var pen = new Pen(brush, 1.5);
        if (pen.CanFreeze) pen.Freeze();

        double[] rows = new double[8];
        int n = 0;
        foreach (UIElement child in _panel.Children)
        {
            var fe = child as FrameworkElement;
            if (fe == null || fe.ActualHeight < 1 || fe.Visibility == Visibility.Collapsed) continue;
            double bottom;
            try { bottom = fe.TranslatePoint(new Point(0, fe.ActualHeight), _panel).Y; }
            catch { continue; }
            bool seen = false;
            for (int i = 0; i < n; i++)
            {
                if (Math.Abs(rows[i] - bottom) < 1.5) { seen = true; break; }
            }
            if (seen) continue;
            if (n == rows.Length)
            {
                var grown = new double[rows.Length * 2];
                Array.Copy(rows, grown, n);
                rows = grown;
            }
            rows[n++] = bottom;
        }

        for (int i = 0; i < n; i++)
        {
            if (rows[i] > height - 2) continue;
            double y = rows[i] - 0.75;
            if (y < 0.75) continue;
            dc.DrawLine(pen, new Point(0, y), new Point(width, y));
        }
    }
}
