using System;
using System.Collections.Generic;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Shapes;
using System.Windows.Threading;

// 换行页签每行补一条通栏横线。最后一行由页签条外框的底边收口，不再叠一条。
//
// 页签条模板里 WrapPanel 外面套了一层 Grid，这里往那个 Grid 里加一个 Canvas 覆盖层画线。
// Canvas 与 WrapPanel 同处一格，坐标天然一致。
public static class RmtTabRowLines
{
    // 由引擎在窗口 Loaded / SizeChanged 时调用：扫出 TabControl 逐个挂载。
    public static void Scan(DependencyObject root)
    {
        if (root == null) return;
        var tabs = root as TabControl;
        if (tabs != null) Attach(tabs);
        int count = VisualTreeHelper.GetChildrenCount(root);
        for (int i = 0; i < count; i++)
            Scan(VisualTreeHelper.GetChild(root, i));
    }

    static void Attach(TabControl tabs)
    {
        var panel = FindWrapHost(tabs);
        if (panel == null) return;
        var host = VisualTreeHelper.GetParent(panel) as Panel;
        if (host == null || host is WrapPanel) return;

        // 已经挂过就直接返回：Scan 会在每次尺寸变化时全树跑一遍，这里要能短路。
        RmtTabRowPainter existing = null;
        foreach (UIElement child in host.Children)
        {
            var canvas = child as Canvas;
            if (canvas != null && canvas.Tag is RmtTabRowPainter)
            {
                existing = canvas.Tag as RmtTabRowPainter;
                break;
            }
        }
        if (existing != null)
        {
            existing.Refresh();
            return;
        }
        var overlay = new Canvas { IsHitTestVisible = false };
        host.Children.Add(overlay);
        var grid = host as Grid;
        if (grid != null)
        {
            // Grid 里后加的子元素默认不占行列，压到面板所在的同一格并铺满。
            Grid.SetRow(overlay, Grid.GetRow(panel));
            Grid.SetColumn(overlay, Grid.GetColumn(panel));
            Grid.SetRowSpan(overlay, Grid.GetRowSpan(panel));
            Grid.SetColumnSpan(overlay, Grid.GetColumnSpan(panel));
            overlay.HorizontalAlignment = HorizontalAlignment.Stretch;
            overlay.VerticalAlignment = VerticalAlignment.Stretch;
        }
        overlay.Tag = new RmtTabRowPainter(panel, overlay);
    }

    static WrapPanel FindWrapHost(DependencyObject root)
    {
        int count = VisualTreeHelper.GetChildrenCount(root);
        for (int i = 0; i < count; i++)
        {
            var child = VisualTreeHelper.GetChild(root, i);
            if (child is ContentPresenter) continue;
            var wrap = child as WrapPanel;
            if (wrap != null && wrap.IsItemsHost) return wrap;
            var found = FindWrapHost(child);
            if (found != null) return found;
        }
        return null;
    }

    // 按子项底边归并出各行；最后一行的底边由外框收口，不进列表。
    internal static void CollectRows(WrapPanel panel, List<double> rows)
    {
        rows.Clear();
        if (panel == null || panel.Children.Count == 0) return;
        double height = panel.ActualHeight;
        if (height < 1) return;
        foreach (UIElement child in panel.Children)
        {
            var fe = child as FrameworkElement;
            if (fe == null || fe.ActualHeight < 1 || fe.Visibility == Visibility.Collapsed) continue;
            double bottom;
            try { bottom = fe.TranslatePoint(new Point(0, fe.ActualHeight), panel).Y; }
            catch { continue; }
            if (bottom > height - 2) continue;
            bool seen = false;
            for (int i = 0; i < rows.Count; i++)
            {
                if (Math.Abs(rows[i] - bottom) < 1.5) { seen = true; break; }
            }
            if (!seen) rows.Add(bottom);
        }
    }
}

sealed class RmtTabRowPainter
{
    readonly WrapPanel _panel;
    readonly Canvas _canvas;
    readonly List<double> _rows = new List<double>();
    bool _pending;

    public RmtTabRowPainter(WrapPanel panel, Canvas canvas)
    {
        _panel = panel;
        _canvas = canvas;
        _panel.SizeChanged += (s, e) => Schedule();
        Schedule();
    }

    // 外部再次挂载时重画一次（换行数量可能变了）。
    public void Refresh() { Schedule(); }

    void Schedule()
    {
        if (_pending) return;
        _pending = true;
        _canvas.Dispatcher.BeginInvoke(new Action(() => { _pending = false; Paint(); }), DispatcherPriority.Render);
    }

    void Paint()
    {
        _canvas.Children.Clear();
        RmtTabRowLines.CollectRows(_panel, _rows);
        if (_rows.Count == 0) return;
        var brush = _panel.TryFindResource("OutlineStroke") as Brush;
        if (brush == null) brush = _panel.TryFindResource("ControlBorder") as Brush;
        if (brush == null) return;
        double width = _canvas.ActualWidth > 1 ? _canvas.ActualWidth : _panel.ActualWidth;
        if (width < 1) return;

        foreach (double bottom in _rows)
        {
            double y = bottom - 0.75;
            if (y < 0.75) continue;
            var line = new Rectangle
            {
                Width = width,
                Height = 1.5,
                Fill = brush,
                IsHitTestVisible = false,
                SnapsToDevicePixels = true,
            };
            Canvas.SetLeft(line, 0);
            Canvas.SetTop(line, y);
            _canvas.Children.Add(line);
        }
    }
}
