using System;
using System.Globalization;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Data;
using System.Windows.Media;

// Mirror the left reserve around the module binding axis, including padding and its offset.
// Bindings keep the center stable while the sidebar, theme or DPI changes.
internal static class MacroRowLayout
{
    private static bool _hooked;
    internal static void EnsureHook()
    {
        if (_hooked) return;
        _hooked = true;
        EventManager.RegisterClassHandler(typeof(Grid), FrameworkElement.SizeChangedEvent,
            new SizeChangedEventHandler((sender, args) => Bind(sender as Grid)));
    }

    private static void Bind(Grid grid)
    {
        if (grid == null || grid.Uid != "RmtMacroRowLayout" || grid.ColumnDefinitions.Count != 13) return;
        var outer = grid.Parent as Grid;
        var border = outer == null ? null : outer.Parent as Border;
        if (outer == null || outer.ColumnDefinitions.Count != 2 || border == null) return;
        var reserve = grid.ColumnDefinitions[11];

        DockPanel trigger = null;
        Grid editor = null;
        foreach (UIElement child in grid.Children)
        {
            if (Grid.GetColumn(child) == 4) trigger = child as DockPanel;
            if (Grid.GetColumn(child) == 7) editor = child as Grid;
        }
        // Tight viewports use the remark field's spare width before any central control is clipped.
        if (trigger != null && editor != null && !BindingOperations.IsDataBound(grid.ColumnDefinitions[2], ColumnDefinition.WidthProperty))
        {
            var fit = new MultiBinding { Converter = new RemarkConverter(grid.ColumnDefinitions[2].Width.Value), Mode = BindingMode.OneWay };
            fit.Bindings.Add(new Binding("ActualWidth") { Source = outer });
            fit.Bindings.Add(new Binding("ActualWidth") { Source = grid.ColumnDefinitions[4] });
            fit.Bindings.Add(new Binding("ActualWidth") { Source = editor });
            fit.Bindings.Add(new Binding("ActualWidth") { Source = grid.ColumnDefinitions[5] });
            fit.Bindings.Add(new Binding("MinWidth") { Source = grid.ColumnDefinitions[6] });
            fit.Bindings.Add(new Binding("Width") { Source = outer.ColumnDefinitions[0] });
            fit.Bindings.Add(new Binding("Width") { Source = grid.ColumnDefinitions[0] });
            fit.Bindings.Add(new Binding("Width") { Source = grid.ColumnDefinitions[1] });
            fit.Bindings.Add(new Binding("Padding") { Source = border });
            fit.Bindings.Add(new Binding("Tag") { Source = grid });
            BindingOperations.SetBinding(grid.ColumnDefinitions[2], ColumnDefinition.WidthProperty, fit);
        }
        if (BindingOperations.IsDataBound(reserve, ColumnDefinition.WidthProperty)) return;
        var binding = new MultiBinding { Converter = new ReserveConverter(), Mode = BindingMode.OneWay };
        for (int i = 0; i < 3; i++)
            binding.Bindings.Add(new Binding("Width") { Source = grid.ColumnDefinitions[i] });
        binding.Bindings.Add(new Binding("Width") { Source = outer.ColumnDefinitions[0] });
        binding.Bindings.Add(new Binding("Padding") { Source = border });
        binding.Bindings.Add(new Binding("Tag") { Source = grid });
        BindingOperations.SetBinding(reserve, ColumnDefinition.WidthProperty, binding);
    }

    private sealed class RemarkConverter : IMultiValueConverter
    {
        private readonly double _maximum;
        internal RemarkConverter(double maximum) { _maximum = maximum; }
        public object Convert(object[] values, Type type, object parameter, CultureInfo culture)
        {
            if (values.Length != 10) return new GridLength(_maximum);
            foreach (object value in values)
                if (value == DependencyProperty.UnsetValue || value == null) return new GridLength(_maximum);
            double available = (double)values[0], trigger = (double)values[1], editor = (double)values[2];
            if (available <= 0 || trigger <= 0 || editor <= 0) return new GridLength(_maximum);
            double middle = trigger + editor + (double)values[3] + (double)values[4];
            var padding = (Thickness)values[8];
            double reserve = (available - middle - 2 * ((GridLength)values[5]).Value - padding.Left + padding.Right + System.Convert.ToDouble(values[9], CultureInfo.InvariantCulture)) / 2;
            double remark = reserve - ((GridLength)values[6]).Value - ((GridLength)values[7]).Value - 4;
            return new GridLength(Math.Max(32, Math.Min(_maximum, remark)));
        }
        public object[] ConvertBack(object value, Type[] types, object parameter, CultureInfo culture)
        {
            throw new NotSupportedException();
        }
    }

    private sealed class ReserveConverter : IMultiValueConverter
    {
        public object Convert(object[] values, Type type, object parameter, CultureInfo culture)
        {
            if (values.Length != 6 || !(values[4] is Thickness)) return DependencyProperty.UnsetValue;
            double width = 0;
            for (int i = 0; i < 4; i++)
            {
                if (!(values[i] is GridLength) || !((GridLength)values[i]).IsAbsolute) return DependencyProperty.UnsetValue;
                width += ((GridLength)values[i]).Value;
            }
            var padding = (Thickness)values[4];
            return new GridLength(Math.Max(0, width + padding.Left - padding.Right - System.Convert.ToDouble(values[5], CultureInfo.InvariantCulture)));
        }
        public object[] ConvertBack(object value, Type[] types, object parameter, CultureInfo culture)
        {
            throw new NotSupportedException();
        }
    }
}

// 跳转线与逻辑树共用视口。仅测量已生成的卡片，避免为离屏行触发虚拟列表实例化。
internal sealed class MacroJumpLayer : Control
{
    private sealed class Link
    {
        public string From, To;
        public bool AtEnd, Visible;
        public Point Start, Finish;
    }

    private readonly Window owner;
    private readonly System.Collections.Generic.List<Link> links = new System.Collections.Generic.List<Link>();

    internal static void SetLinks(Border host, Window owner, string data)
    {
        var layer = host.Child as MacroJumpLayer;
        if (String.IsNullOrEmpty(data))
        {
            host.Child = null;
            return;
        }
        if (layer == null) host.Child = layer = new MacroJumpLayer(owner);
        layer.links.Clear();
        foreach (string pair in data.Split(';'))
        {
            string[] fields = pair.Split(':');
            if (fields.Length == 3)
                layer.links.Add(new Link { From = "CardInner_" + fields[0], To = "CardInner_" + fields[1], AtEnd = fields[2] == "end" });
        }
        layer.Refresh(null, EventArgs.Empty);
        layer.InvalidateVisual();
    }

    private MacroJumpLayer(Window owner)
    {
        this.owner = owner;
        Focusable = false;
        SetResourceReference(ForegroundProperty, "Accent");
        Loaded += delegate { LayoutUpdated += Refresh; Refresh(null, EventArgs.Empty); };
        Unloaded += delegate { LayoutUpdated -= Refresh; };
    }

    private bool Anchor(string name, bool atEnd, out Point point)
    {
        point = new Point();
        var row = owner.FindName(name) as StackPanel;
        if (row == null || !row.IsVisible || !row.IsArrangeValid || row.Children.Count < 5 || !owner.IsAncestorOf(row))
            return false;
        // AppendCardContent 固定在行尾追加图标、三个调试标记和文字。
        var icon = row.Children[row.Children.Count - 5] as Image;
        if (icon == null) return false;
        point = icon.TranslatePoint(new Point(-4, icon.ActualHeight / 2), this);
        if (atEnd) point.Y = row.TranslatePoint(new Point(0, row.ActualHeight - 2), this).Y;
        return true;
    }

    private void Refresh(object sender, EventArgs args)
    {
        if (!IsVisible || !owner.IsAncestorOf(this)) return;
        bool changed = false;
        foreach (var link in links)
        {
            Point a, b = new Point();
            bool visible = Anchor(link.From, false, out a) && Anchor(link.To, link.AtEnd, out b);
            if (visible != link.Visible || a != link.Start || b != link.Finish)
            {
                link.Visible = visible;
                link.Start = a;
                link.Finish = b;
                changed = true;
            }
        }
        if (changed) InvalidateVisual();
    }

    protected override void OnRender(DrawingContext dc)
    {
        var line = new Pen(Foreground, 1.5) { DashStyle = new DashStyle(new double[] { 4, 3 }, 0) };
        var tip = new Pen(Foreground, 1.5);
        int lane = 0;
        foreach (var link in links)
        {
            if (!link.Visible) continue;
            Point a = link.Start, b = link.Finish;
            double x = Math.Max(3, Math.Min(a.X, b.X) - 14 - 4 * (lane++ % 3));
            var path = new StreamGeometry();
            using (var ctx = path.Open())
            {
                ctx.BeginFigure(a, false, false);
                ctx.LineTo(new Point(x, a.Y), true, false);
                ctx.LineTo(new Point(x, b.Y), true, false);
                ctx.LineTo(b, true, false);
            }
            dc.DrawGeometry(null, line, path);
            dc.DrawLine(tip, new Point(b.X - 4, b.Y - 3), b);
            dc.DrawLine(tip, new Point(b.X - 4, b.Y + 3), b);
        }
    }
}
