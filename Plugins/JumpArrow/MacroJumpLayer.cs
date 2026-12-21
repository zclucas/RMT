using System;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;

// 跳转线与逻辑树共用视口。仅测量已生成的卡片，避免为离屏行触发虚拟列表实例化。
internal sealed class MacroJumpLayer : Control
{
    private sealed class Link
    {
        public string From, To;
        public bool AtEnd, Visible, Selected;
        public Point Start, Finish;
    }

    private readonly Window owner;
    private readonly System.Collections.Generic.List<Link> links = new System.Collections.Generic.List<Link>();
    private ListBox tree;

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
        Loaded += delegate {
            tree = owner.FindName("MacroTree") as ListBox;
            if (tree != null) tree.SelectionChanged += OnSelectionChanged;
            LayoutUpdated += Refresh;
            Refresh(null, EventArgs.Empty);
        };
        Unloaded += delegate {
            if (tree != null) tree.SelectionChanged -= OnSelectionChanged;
            tree = null;
            LayoutUpdated -= Refresh;
        };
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

    private void OnSelectionChanged(object sender, SelectionChangedEventArgs args)
    {
        Refresh(sender, EventArgs.Empty);
    }

    private bool IsRowSelected(string name)
    {
        DependencyObject cur = owner.FindName(name) as DependencyObject;
        while (cur != null)
        {
            var item = cur as ListBoxItem;
            if (item != null) return item.IsSelected;
            cur = VisualTreeHelper.GetParent(cur);
        }
        return false;
    }

    private void Refresh(object sender, EventArgs args)
    {
        if (!IsVisible || !owner.IsAncestorOf(this)) return;
        bool changed = false;
        foreach (var link in links)
        {
            Point a, b = new Point();
            bool visible = Anchor(link.From, false, out a) && Anchor(link.To, link.AtEnd, out b);
            bool selected = visible && IsRowSelected(link.From);
            if (visible != link.Visible || selected != link.Selected || a != link.Start || b != link.Finish)
            {
                link.Visible = visible;
                link.Selected = selected;
                link.Start = a;
                link.Finish = b;
                changed = true;
            }
        }
        if (changed) InvalidateVisual();
    }

    protected override void OnRender(DrawingContext dc)
    {
        var dimBrush = Foreground.Clone();
        dimBrush.Opacity = 0.45;
        if (dimBrush.CanFreeze) dimBrush.Freeze();
        var normalLine = new Pen(dimBrush, 1.2) { DashStyle = new DashStyle(new double[] { 4, 3 }, 0) };
        var normalTip = new Pen(dimBrush, 1.2);
        var activeLine = new Pen(Foreground, 2.6) { DashStyle = new DashStyle(new double[] { 5, 3 }, 0) };
        var activeTip = new Pen(Foreground, 2.6);

        int lane = 0;
        for (int pass = 0; pass < 2; pass++)
        {
            bool drawSelected = (pass == 1);
            foreach (var link in links)
            {
                if (!link.Visible || link.Selected != drawSelected) continue;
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
                if (drawSelected)
                {
                    dc.DrawGeometry(null, activeLine, path);
                    dc.DrawLine(activeTip, new Point(b.X - 6, b.Y - 4.5), b);
                    dc.DrawLine(activeTip, new Point(b.X - 6, b.Y + 4.5), b);
                }
                else
                {
                    dc.DrawGeometry(null, normalLine, path);
                    dc.DrawLine(normalTip, new Point(b.X - 4, b.Y - 3), b);
                    dc.DrawLine(normalTip, new Point(b.X - 4, b.Y + 3), b);
                }
            }
        }
    }
}
