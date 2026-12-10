// =============================================================================
// 流式瀑布流布局：按容器可用宽度决定列数（1..N），卡片按实际渲染高度
// 依次投给当前最矮的列，内容自然穿插排布，各列底部尽量齐平。
//
// 与「固定左右分组」的区别：分组是写死的，瀑布流是根据高度动态分配。
// 与「行对齐」的区别：行对齐要求同一行等高，瀑布流让每列独立堆叠。
//
// 列容器数量随列数变化，用 List<StackPanel> 管理；卡片对象只在列之间移动，
// 不重建，Name / 绑定 / 事件都不受影响。
//
// 踩过的坑（务必保留这些保护）：
//   1. 搬动卡片前必须先从原父级移除，否则抛
//      「指定的元素已经是另一个元素的逻辑子元素」，重排半途中断会让画面空白。
//   2. 列数切换要带迟滞，否则拖动窗口时在阈值附近反复重建，画面闪烁。
//   3. 重排后会再次触发 SizeChanged，需要静默期避免死循环。
//   4. 首轮卡片尚未测量，ActualHeight 为 0，先按顺序轮流放，排完补一次按高度分配。
// =============================================================================
using System;
using System.Collections.Generic;
using System.Runtime.CompilerServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Controls.Primitives;
using System.Windows.Threading;

public partial class AhkWpfEngine
{
    private sealed class CascadeState
    {
        public readonly List<UIElement> Items = new List<UIElement>();
        public readonly List<StackPanel> Columns = new List<StackPanel>();
        public double Slot = 300;       // 单列最小宽度
        public double Gap = 18;         // 列间距
        public int ColCap = 2;          // 最多几列
        public int Cols = -1;           // 上次应用的列数
        public bool Busy;
        public bool Pending;
        public DateTime LastLayoutUtc;  // 上次重排时间，用于静默期判断
        public bool QuietTimerScheduled;
        public bool HeightPassScheduled;
        public bool LaidOutWithHeights;
    }

    private static readonly ConditionalWeakTable<Grid, CascadeState> _cascadeStates =
        new ConditionalWeakTable<Grid, CascadeState>();

    private const string CascadeTag = "RmtCascadeCard";

    // 命令入口：ctrl|AdaptiveColumns|<最小列宽>|<间距>|<最多列数>|<未用>
    private static void ApplyAdaptiveColumns(Grid grid, double slot, double gap, int colCap, double maxWidth)
    {
        if (grid == null) return;
        if (slot < 40) slot = 300;
        if (gap < 0) gap = 18;
        if (colCap < 1) colCap = 2;

        CascadeState st;
        if (!_cascadeStates.TryGetValue(grid, out st))
        {
            st = new CascadeState();
            _cascadeStates.Add(grid, st);
            grid.SizeChanged += CascadeGrid_SizeChanged;
        }

        // 首次调用或内容被外部重建：收集待排卡片（Grid 的直接子项）
        if (st.Items.Count == 0 || !IsCascadeLayout(grid))
        {
            st.Items.Clear();
            foreach (UIElement child in grid.Children)
                if (child != null) st.Items.Add(child);
            st.Cols = -1;
            st.LaidOutWithHeights = false;
        }

        st.Slot = slot;
        st.Gap = gap;
        st.ColCap = colCap;
        ScheduleCascade(grid, st);
    }

    private static void CascadeGrid_SizeChanged(object sender, SizeChangedEventArgs e)
    {
        Grid grid = sender as Grid;
        if (grid == null) return;
        CascadeState st;
        if (_cascadeStates.TryGetValue(grid, out st))
            ScheduleCascade(grid, st);
    }

    private static void ScheduleCascade(Grid grid, CascadeState st)
    {
        if (st.Pending) return;
        st.Pending = true;
        grid.Dispatcher.BeginInvoke(new Action(() =>
        {
            st.Pending = false;
            RelayoutCascade(grid, st);
        }), DispatcherPriority.Loaded);
    }

    // 排过之后子项是列容器（StackPanel）；尚未排时是卡片本身
    private static bool IsCascadeLayout(Grid grid)
    {
        if (grid.Children.Count == 0) return true;
        foreach (UIElement child in grid.Children)
        {
            if (child is StackPanel) return true;
            var fe = child as FrameworkElement;
            if (fe == null || !(fe.Tag is string) || (string)fe.Tag != CascadeTag) return false;
        }
        return true;
    }

    private static void RelayoutCascade(Grid grid, CascadeState st)
    {
        if (st.Busy || st.Items.Count == 0) return;

        // 刚排过就跳过：搬动卡片会再次触发 SizeChanged，不挡住会形成循环。
        // 跳过时排一次补排，避免停手后列数停在旧值。
        if ((DateTime.UtcNow - st.LastLayoutUtc).TotalMilliseconds < 120)
        {
            ScheduleAfterQuiet(grid, st);
            return;
        }

        st.Busy = true;
        try
        {
            RelayoutCascadeCore(grid, st);
        }
        catch (Exception ex)
        {
            // 异常转储是给宿主读取的产物，不是日志：放 Cache\Build，日志只留一条摘要。
            try
            {
                System.IO.File.AppendAllText(System.IO.Path.Combine(GetBuildDir(), "AdaptiveLayoutError.log"),
                    DateTime.Now.ToString("yyyy-MM-dd HH:mm:ss.fff") + "\n" + ex + "\n\n");
            }
            catch { }
            LogLine("error", "Engine:Adaptive", "Relayout cascade failed: " + ex.Message + " (dump: AdaptiveLayoutError.log)");
        }
        finally { st.Busy = false; }
    }

    private static void RelayoutCascadeCore(Grid grid, CascadeState st)
    {
        double avail = grid.ActualWidth;
        if (double.IsNaN(avail) || avail <= 0) return;

        // 能放几列：N 列需要 N*Slot + (N-1)*Gap
        int cols = 1;
        for (int n = st.ColCap; n >= 1; n--)
        {
            if (avail >= n * st.Slot + (n - 1) * st.Gap) { cols = n; break; }
        }
        if (cols > st.Items.Count) cols = Math.Max(1, st.Items.Count);

        // 列宽一小于一列所需就减列。问号贴在行末，多留余量会先把它挡住。

        // 是否已拿到真实高度
        bool haveHeights = false;
        foreach (UIElement it in st.Items)
        {
            var f = it as FrameworkElement;
            if (f != null && f.ActualHeight > 1) { haveHeights = true; break; }
        }

        // 列数没变、且上次已按高度排过 => 无需重排。
        // 例外：首轮按轮流放，拿到高度后必须再排一次。
        bool needHeightPass = haveHeights && !st.LaidOutWithHeights;
        if (cols == st.Cols && !needHeightPass) return;

        st.Cols = cols;

        // 先把所有卡片从原父级摘下来。
        // 只清列容器不够：列数变化时被丢弃的容器里还挂着卡片，
        // 直接 Add 到新容器会抛「指定的元素已经是另一个元素的逻辑子元素」。
        foreach (UIElement item in st.Items)
        {
            if (item == null) continue;
            var parent = System.Windows.Media.VisualTreeHelper.GetParent(item) as Panel;
            if (parent != null && parent.Children.Contains(item))
                parent.Children.Remove(item);
            else if (grid.Children.Contains(item))
                grid.Children.Remove(item);
        }

        // 重建列容器（列数变了就必须重建）
        grid.Children.Clear();
        grid.ColumnDefinitions.Clear();
        grid.RowDefinitions.Clear();
        grid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        st.Columns.Clear();

        for (int c = 0; c < cols; c++)
        {
            if (c > 0)
                grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(st.Gap) });
            grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });

            var panel = new StackPanel { VerticalAlignment = VerticalAlignment.Top };
            Grid.SetRow(panel, 0);
            Grid.SetColumn(panel, c * 2);
            grid.Children.Add(panel);
            st.Columns.Add(panel);
        }

        // 分配。
        // 有真实高度：按高度降序（LPT）投给当前最矮的列，最后按原顺序回填。
        //   顺序贪心会让先放的大卡占住一列，后续全挤到另一列；
        //   高的先处理能让各列负载更均衡。
        // 无高度（首轮）：按顺序轮流放，至少不会全堆一列。
        var colOf = new int[st.Items.Count];

        if (haveHeights)
        {
            var order = new List<KeyValuePair<int, double>>();
            for (int i = 0; i < st.Items.Count; i++)
            {
                var fe = st.Items[i] as FrameworkElement;
                if (fe == null) continue;
                double h = fe.ActualHeight;
                if (double.IsNaN(h) || h <= 0) h = fe.MinHeight > 0 ? fe.MinHeight : 100;
                order.Add(new KeyValuePair<int, double>(i, h));
            }
            order.Sort((a, b) => b.Value.CompareTo(a.Value));

            var heights = new double[cols];
            foreach (var pair in order)
            {
                int target = 0;
                for (int c = 1; c < cols; c++)
                    if (heights[c] < heights[target]) target = c;
                colOf[pair.Key] = target;
                heights[target] += pair.Value;
            }
        }
        else
        {
            for (int i = 0; i < st.Items.Count; i++)
                colOf[i] = i % cols;
        }

        // 按原始顺序回填，保证同一列内卡片顺序与配置项顺序一致
        for (int i = 0; i < st.Items.Count; i++)
        {
            var fe = st.Items[i] as FrameworkElement;
            if (fe == null) continue;
            fe.Tag = CascadeTag;
            st.Columns[colOf[i]].Children.Add(fe);
        }

        st.LaidOutWithHeights = haveHeights;
        st.LastLayoutUtc = DateTime.UtcNow;

        // 首轮没有真实高度，只能轮流放。排完后补一次按高度分配，
        // 否则首屏会停在轮流的结果，拉伸窗口后才变 —— 两次布局不一样。
        if (!haveHeights) ScheduleHeightPass(grid, st);
    }

    // 首轮排完后补一次按高度分配。
    // 用 Render 优先级：此时通常已完成测量，又早于用户看到画面变化，不会闪一下再跳。
    // 但 Render 有时仍读不到实际高度（卡片刚挂进新的列容器，还没走完一轮布局），
    // 那样补排会再次走「轮流放」分支、结果和首轮一样。所以这里做有限重试：
    // 高度还无效就降一级优先级再排，最多 5 次，避免无限循环。
    private static void ScheduleHeightPass(Grid grid, CascadeState st)
    {
        ScheduleHeightPass(grid, st, 0);
    }

    private static void ScheduleHeightPass(Grid grid, CascadeState st, int attempt)
    {
        if (attempt > 5) return;
        if (st.HeightPassScheduled) return;
        st.HeightPassScheduled = true;
        var priority = attempt == 0 ? DispatcherPriority.Render
            : attempt == 1 ? DispatcherPriority.Loaded
            : DispatcherPriority.Background;
        grid.Dispatcher.BeginInvoke(new Action(() =>
        {
            st.HeightPassScheduled = false;
            if (st.Busy || st.Items.Count == 0) return;

            // 检查是否终于拿到有效高度
            bool gotHeights = false;
            foreach (UIElement it in st.Items)
            {
                var f = it as FrameworkElement;
                if (f != null && f.ActualHeight > 1) { gotHeights = true; break; }
            }
            if (!gotHeights)
            {
                // 还没测量好，稍后再试；不置 LaidOutWithHeights，保持「待按高度排」状态
                grid.Dispatcher.BeginInvoke(new Action(() => ScheduleHeightPass(grid, st, attempt + 1)),
                    DispatcherPriority.Background);
                return;
            }

            st.LaidOutWithHeights = false;
            st.LastLayoutUtc = DateTime.MinValue;   // 绕过静默期，立刻排
            RelayoutCascade(grid, st);
        }), priority);
    }

    private static void ScheduleAfterQuiet(Grid grid, CascadeState st)
    {
        if (st.QuietTimerScheduled) return;
        st.QuietTimerScheduled = true;
        var timer = new DispatcherTimer(DispatcherPriority.Loaded)
        {
            Interval = TimeSpan.FromMilliseconds(140)
        };
        timer.Tick += (s, e) =>
        {
            timer.Stop();
            st.QuietTimerScheduled = false;
            if (st.Busy) return;
            RelayoutCascade(grid, st);
        };
        timer.Start();
    }

    // ---------------------------------------------------------------------
    // UniformGrid 自适应列数：格子等分，列数随容器宽度变化。
    // ---------------------------------------------------------------------
    private sealed class UniformState
    {
        public double CellMin = 200;
        public int MaxCols = 3;
        public int Cols = -1;
        public double LastNeed = 200; // 上次用于算列数的单格需求宽度（含内容实测）
        public bool Pending;
    }

    private static readonly ConditionalWeakTable<UniformGrid, UniformState> _uniformStates =
        new ConditionalWeakTable<UniformGrid, UniformState>();

    private static void ApplyAdaptiveUniform(UniformGrid grid, double cellMin, int maxCols)
    {
        if (grid == null) return;
        if (cellMin < 60) cellMin = 200;
        if (maxCols < 1) maxCols = 3;

        UniformState st;
        if (!_uniformStates.TryGetValue(grid, out st))
        {
            st = new UniformState();
            _uniformStates.Add(grid, st);
            grid.SizeChanged += UniformGrid_SizeChanged;
        }
        st.CellMin = cellMin;
        st.MaxCols = maxCols;
        st.Cols = -1;
        ScheduleUniform(grid, st);
    }

    private static void UniformGrid_SizeChanged(object sender, SizeChangedEventArgs e)
    {
        UniformGrid grid = sender as UniformGrid;
        if (grid == null) return;
        UniformState st;
        if (_uniformStates.TryGetValue(grid, out st))
            ScheduleUniform(grid, st);
    }

    // 单格真实需求：AHK 传入的 CellMin 与子项无约束测量宽度取较大值。
    // 只靠 CellMin 时，外层一列把卡片拉宽后仍可能排两列，格子比内容窄就把右侧裁掉。
    private static double MeasureUniformCellNeed(UniformGrid grid, double cellMin)
    {
        double need = cellMin;
        foreach (UIElement child in grid.Children)
        {
            if (child == null || child.Visibility == Visibility.Collapsed) continue;
            child.Measure(new Size(double.PositiveInfinity, double.PositiveInfinity));
            double w = child.DesiredSize.Width;
            if (!double.IsNaN(w) && !double.IsInfinity(w) && w > need)
                need = w;
        }
        return need;
    }

    private static void ScheduleUniform(UniformGrid grid, UniformState st)
    {
        if (st.Pending) return;
        st.Pending = true;
        grid.Dispatcher.BeginInvoke(new Action(() =>
        {
            st.Pending = false;
            double avail = grid.ActualWidth;
            if (double.IsNaN(avail) || avail <= 0) return;

            double need = MeasureUniformCellNeed(grid, st.CellMin);
            st.LastNeed = need;

            int cols = (int)Math.Floor(avail / need);
            if (cols < 1) cols = 1;
            if (cols > st.MaxCols) cols = st.MaxCols;
            // 迟滞只在「仍能完整放下当前列数」时保留，避免差几像素就闪列，
            // 也避免旧逻辑减 30 后继续两列、格子比内容窄把右侧裁掉。
            if (cols < st.Cols && avail + 0.5 >= st.Cols * need) cols = st.Cols;
            if (cols == st.Cols && grid.Columns == cols) return;

            st.Cols = cols;
            if (grid.Columns != cols) grid.Columns = cols;
        }), DispatcherPriority.Loaded);
    }
}
