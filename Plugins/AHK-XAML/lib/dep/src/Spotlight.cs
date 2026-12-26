using System;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Documents;
using System.Windows.Input;
using System.Windows.Markup;
using System.Windows.Media;

// 独立于内容树的交互遮罩。协议为「控件名|卡片 XAML」或「列表名:行 ID:操作 Tag|卡片 XAML」。
// 后续只传目标即可移动孔位，"-" 遮住整个窗口，空字符串移除。卡片保持自己的焦点和输入状态。
public partial class AhkWpfEngine
{
    private SpotlightAdorner spotlight;

    private void SetSpotlight(string value)
    {
        int split = value.IndexOf('|');
        if (spotlight != null && (value.Length == 0 || split >= 0))
        {
            var card = spotlight.Card;
            spotlight.Remove();
            spotlight = null;
            if (_boundEventCtrls != null)
            {
                foreach (var entry in _boundEventCtrls.ToArray())
                {
                    var ctrl = entry.Value as FrameworkElement;
                    if (ctrl != null && (ctrl == card || card.IsAncestorOf(ctrl)))
                        _boundEventCtrls.Remove(entry.Key);
                }
            }
            UnregisterNamesRecursive(card);
            _controlCache.Clear();
        }
        if (value.Length == 0) return;
        if (split >= 0)
        {
            var root = win.Content as FrameworkElement;
            var layer = root == null ? null : AdornerLayer.GetAdornerLayer(root);
            if (layer == null) return;
            var card = (FrameworkElement)XamlReader.Parse(value.Substring(split + 1));
            ApplyUiMetricsTo(card);
            RegisterAddedNames(card);
            spotlight = new SpotlightAdorner(win, root, layer, card);
            value = value.Substring(0, split);
        }
        if (spotlight == null) return;
        string[] target = value.Split(':');
        var control = value == "-" ? null : FindControlByPath(target[0]) as FrameworkElement;
        spotlight.Aim(control, target.Length == 3 ? target[1] : null, target.Length == 3 ? target[2] : null);
    }

    private sealed class SpotlightAdorner : Adorner
    {
        readonly Window window;
        readonly AdornerLayer layer;
        public readonly FrameworkElement Card;
        readonly VisualCollection visuals;
        readonly Brush shade = new SolidColorBrush(Color.FromArgb(155, 12, 24, 43));
        FrameworkElement scope, target;
        string rowId, action;
        Rect hole = Rect.Empty;

        public SpotlightAdorner(Window w, FrameworkElement root, AdornerLayer l, FrameworkElement card)
            : base(root)
        {
            window = w;
            layer = l;
            Card = card;
            visuals = new VisualCollection(this) { card };
            layer.Add(this);
            LayoutUpdated += Refresh;
            w.PreviewKeyDown += FilterKeys;
            w.PreviewMouseWheel += BlockWheel;
            w.PreviewMouseRightButtonDown += BlockRight;
            w.Closed += Closed;
        }

        public void Remove()
        {
            LayoutUpdated -= Refresh;
            window.PreviewKeyDown -= FilterKeys;
            window.PreviewMouseWheel -= BlockWheel;
            window.PreviewMouseRightButtonDown -= BlockRight;
            window.Closed -= Closed;
            layer.Remove(this);
        }

        void Closed(object sender, EventArgs args) { Remove(); }
        void BlockWheel(object sender, MouseWheelEventArgs e) { e.Handled = true; }
        void BlockRight(object sender, MouseButtonEventArgs e) { e.Handled = true; }
        void FilterKeys(object sender, KeyEventArgs e)
        {
            var focus = Keyboard.FocusedElement as UIElement;
            if (e.Key == Key.Tab || e.Key == Key.System && e.SystemKey != Key.F4)
                e.Handled = true;
            else if (focus == null || (!Card.IsAncestorOf(focus) && focus != target))
                e.Handled = true;
        }

        public void Aim(FrameworkElement element, string row, string tag)
        {
            scope = element;
            rowId = row;
            action = tag;
            target = null;
            if (row == null && scope != null) scope.BringIntoView();
            Refresh(null, EventArgs.Empty);
        }

        bool Matches(FrameworkElement e)
        {
            if (e == null || !e.IsVisible || !e.IsEnabled || !e.IsHitTestVisible) return false;
            if (rowId == null) return e == scope;
            var item = e.DataContext as VLItem;
            return item != null && item.Id == rowId && (e.Tag as string) == action;
        }

        FrameworkElement FindTarget(DependencyObject node)
        {
            var el = node as FrameworkElement;
            if (el != null && !el.IsVisible) return null;
            if (Matches(el)) return el;
            for (int i = 0; i < VisualTreeHelper.GetChildrenCount(node); i++)
            {
                var found = FindTarget(VisualTreeHelper.GetChild(node, i));
                if (found != null) return found;
            }
            return null;
        }

        // 虚拟行随滚动被回收，吸顶模块头也会换实例。孔位只认当前可见且能实际命中目标的区域。
        void Refresh(object sender, EventArgs args)
        {
            var root = (FrameworkElement)AdornedElement;
            if (scope == null) target = null;
            else if (rowId == null) target = scope;
            else if (!Matches(target) || !scope.IsAncestorOf(target)) target = FindTarget(scope);
            Rect r = Rect.Empty;
            if (Matches(target) && root.IsAncestorOf(target) && target.ActualWidth > 0 && target.ActualHeight > 0)
            {
                r = target.TransformToAncestor(root).TransformBounds(new Rect(target.RenderSize));
                r.Intersect(new Rect(root.RenderSize));
                if (!r.IsEmpty && !HitsTarget(new Point(r.X + r.Width / 2, r.Y + r.Height / 2)))
                {
                    r = Rect.Empty;
                    target = null;
                }
            }
            if (r == hole) return;
            hole = r;
            InvalidateArrange();
            InvalidateVisual();
        }

        bool HitsTarget(Point p)
        {
            if (!Matches(target)) return false;
            var hit = AdornedElement.InputHitTest(p) as DependencyObject;
            return hit != null && (hit == target || target.IsAncestorOf(hit));
        }

        protected override HitTestResult HitTestCore(PointHitTestParameters hit)
        {
            var p = hit.HitPoint;
            if (hole.Contains(p) && HitsTarget(p)) return null;
            return new PointHitTestResult(this, p);
        }

        protected override int VisualChildrenCount { get { return visuals.Count; } }
        protected override Visual GetVisualChild(int index) { return visuals[index]; }
        protected override Size MeasureOverride(Size constraint)
        {
            var size = AdornedElement.RenderSize;
            Card.Measure(new Size(Math.Max(0, size.Width - 24), Math.Max(0, size.Height - 16)));
            return size;
        }

        protected override Size ArrangeOverride(Size size)
        {
            var card = Card.DesiredSize;
            double x = (size.Width - card.Width) / 2, y = (size.Height - card.Height) / 2;
            if (!hole.IsEmpty)
            {
                const double gap = 18;
                x = hole.X + (hole.Width - card.Width) / 2;
                if (size.Height - hole.Bottom >= card.Height + gap + 8) y = hole.Bottom + gap;
                else if (hole.Top >= card.Height + gap + 8) y = hole.Top - card.Height - gap;
                else x = hole.Left > size.Width - hole.Right ? hole.Left - gap - card.Width : hole.Right + gap;
            }
            x = Math.Max(8, Math.Min(x, size.Width - card.Width - 8));
            Card.Arrange(new Rect(new Point(x, y), card));
            return size;
        }

        protected override void OnRender(DrawingContext dc)
        {
            var bounds = new RectangleGeometry(new Rect(RenderSize));
            if (hole.IsEmpty) { dc.DrawGeometry(shade, null, bounds); return; }
            var box = hole;
            box.Inflate(4, 4);
            var cut = new RectangleGeometry(box, 7, 7);
            dc.DrawGeometry(shade, null, new CombinedGeometry(GeometryCombineMode.Exclude, bounds, cut));
            dc.DrawGeometry(null, new Pen(Brushes.White, 5), cut);
            dc.DrawGeometry(null, new Pen(new SolidColorBrush(Color.FromRgb(0, 119, 224)), 3), cut);
        }
    }
}
