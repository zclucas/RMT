using System;
using System.Collections.Generic;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Documents;
using System.Windows.Media;

namespace AHKXAML
{
    internal struct JumpArrowPair
    {
        public int From;
        public int To;
        public int FromDepth;
        public int ToDepth;
        public JumpArrowPair(int from, int to, int fromDepth, int toDepth)
        {
            From = from;
            To = to;
            FromDepth = fromDepth;
            ToDepth = toDepth;
        }
    }

    internal sealed class JumpArrowAdorner : Adorner
    {
        private readonly ListBox _tree;
        private readonly List<JumpArrowPair> _arrows = new List<JumpArrowPair>();
        private bool _scrollHooked;

        public JumpArrowAdorner(ListBox tree) : base(tree)
        {
            _tree = tree;
            IsHitTestVisible = false;
        }

        public void SetArrows(List<JumpArrowPair> arrows)
        {
            _arrows.Clear();
            if (arrows != null)
                _arrows.AddRange(arrows);
            EnsureScrollHook();
            InvalidateVisual();
            _tree.Dispatcher.BeginInvoke(new Action(() => InvalidateVisual()), System.Windows.Threading.DispatcherPriority.Loaded);
        }

        private void EnsureScrollHook()
        {
            if (_scrollHooked) return;
            _tree.AddHandler(ScrollViewer.ScrollChangedEvent, new ScrollChangedEventHandler((s, e) => InvalidateVisual()));
            _scrollHooked = true;
        }

        protected override void OnRender(DrawingContext dc)
        {
            if (_arrows.Count == 0 || _tree.Items.Count == 0)
                return;

            double treeH = _tree.ActualHeight;
            double treeW = _tree.ActualWidth;
            if (treeH <= 0 || treeW <= 0)
                return;

            dc.PushClip(new RectangleGeometry(new Rect(0, 0, treeW, treeH)));
            try
            {
                var brush = _tree.TryFindResource("TextMuted") as Brush ?? new SolidColorBrush(Color.FromArgb(180, 180, 180, 180));
                var pen = new Pen(brush, 1.2) { DashStyle = new DashStyle(new double[] { 4, 3 }, 0) };
                var solidPen = new Pen(brush, 1.2);
                pen.Freeze();
                solidPen.Freeze();

                for (int i = 0; i < _arrows.Count; i++)
                {
                    int fromIdx = _arrows[i].From;
                    int toIdx = _arrows[i].To;
                    if (fromIdx < 0 || toIdx < 0 || fromIdx >= _tree.Items.Count || toIdx >= _tree.Items.Count)
                        continue;

                    double? yFrom = GetItemCenterY(fromIdx, treeH);
                    double? yTo = GetItemCenterY(toIdx, treeH);
                    if (!yFrom.HasValue && !yTo.HasValue)
                        continue;

                    double y1 = yFrom.HasValue ? yFrom.Value : (fromIdx < toIdx ? -4 : treeH + 4);
                    double y2 = yTo.HasValue ? yTo.Value : (toIdx < fromIdx ? -4 : treeH + 4);

                    double xFrom = 18 + _arrows[i].FromDepth * 16;
                    double xTo = 18 + _arrows[i].ToDepth * 16;
                    double xLeft = Math.Max(4, 10 - (i % 3) * 3);

                    dc.DrawLine(pen, new Point(xFrom, y1), new Point(xLeft, y1));
                    dc.DrawLine(pen, new Point(xLeft, y1), new Point(xLeft, y2));
                    dc.DrawLine(pen, new Point(xLeft, y2), new Point(xTo, y2));

                    dc.DrawLine(solidPen, new Point(xTo - 4, y2 - 3.5), new Point(xTo, y2));
                    dc.DrawLine(solidPen, new Point(xTo - 4, y2 + 3.5), new Point(xTo, y2));
                }
            }
            finally
            {
                dc.Pop();
            }
        }

        private double? GetItemCenterY(int index, double treeH)
        {
            var item = _tree.ItemContainerGenerator.ContainerFromIndex(index) as FrameworkElement;
            if (item == null || !item.IsVisible)
                return null;
            var pt = item.TranslatePoint(new Point(0, item.ActualHeight / 2.0), _tree);
            if (pt.Y < -20 || pt.Y > treeH + 20)
                return null;
            return pt.Y;
        }
    }
}
