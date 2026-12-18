// =============================================================================
// Virtual list: VL_* host & data model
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
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Markup;
using Color = System.Windows.Media.Color;


// ---- Epic5 虚拟列表（VL_* 命令，只加不改既有桥接契约）----
// 载体：ListBox + ObservableCollection + DataTemplate + VirtualizingStackPanel(Recycling)。
// 行 ID 约定 R<t>_<i>，折叠头 F<t>_<f>；字段分隔 \x1F(US)、行分隔 \x1E(RS)。
// 事件回传：EVENT|<winId>|<listName>|VL_CLICK|LengthPrefix("id\x1Faction")
//           EVENT|<winId>|<listName>|VL_CHANGE|LengthPrefix("id\x1Ffield\x1Fvalue")
//           EVENT|<winId>|<listName>|VL_COMMIT_ALL|首行空，后续 k=LengthPrefix("id\x1Ffield\x1Fvalue")
// 批量结构变更集合：ResetTo 只发一次 Reset 通知。逐条 RemoveAt/Insert 触发容器回收抖动
// （ComboBox 重绑复位→伪 SelectionChanged→重入布局），折叠 250ms 即此根源。
public class VListCollection : System.Collections.ObjectModel.ObservableCollection<object>
{
    public void ResetTo(System.Collections.Generic.IList<object> newItems)
    {
        this.Items.Clear();
        for (int i = 0; i < newItems.Count; i++)
            this.Items.Add(newItems[i]);
        this.OnCollectionChanged(new System.Collections.Specialized.NotifyCollectionChangedEventArgs(
            System.Collections.Specialized.NotifyCollectionChangedAction.Reset));
    }
}

public class VirtualListHost
{
    private static readonly System.Collections.Generic.Dictionary<string, VirtualListHost> _hosts =
        new System.Collections.Generic.Dictionary<string, VirtualListHost>();

    private System.Windows.Window _win;
    private string _winId, _listName;
    private Action<string> _send;
    private ListBox _lb;
    private Action<string, Action<ImageSource>> _requestIcon;
    private VListCollection _items = new VListCollection();
    private System.Collections.Generic.Dictionary<string, object> _byId =
        new System.Collections.Generic.Dictionary<string, object>();
    private bool _hooked;
    private bool _bringingRow;
    private bool _suppressCommit;
    private bool _suppressChange; // 结构操作布局期：压制容器回收产生的伪 SelectionChanged/LostFocus
    private bool _initialRelayoutQueued;
    private string _rowSelId = "";
    // §11 VL 拖拽：按下起点 + 是否已武装（交互控件上不启动）
    private Point _dragStartPoint;
    private bool _dragArmed;
    private VLItem _pressItem;   // 按下时所在的那一行（行自己的 Preview 处理器写入），拖拽起点不再靠坐标反查
    private Popup _ghostPopup;
    private TextBlock _ghostText;
    private Popup _insertPopup;
    private Border _insertBar;
    private ListBoxItem _insertTarget;
    private bool _insertBefore;
    // 表类型 enabled 标志（VL_INIT 首行 T<t>_0 注入，per host 恒定）；默认 true 兼容不带标志的调用
    private bool _tkBtnEn = true;
    private bool _tkTypeEn = true;
    private bool _loopEn = true;
    private bool _foldTKTypeEn = true;
    // 吸顶折叠头：overlay 容器 + 当前钉住的 fold + 惰性 ScrollViewer
    private System.Windows.Controls.ContentControl _sticky;
    private VListFold _stickyFold;
    private readonly TranslateTransform _stickyShift = new TranslateTransform();
    private readonly RectangleGeometry _stickyClip = new RectangleGeometry();
    private System.Windows.Controls.ScrollViewer _sv;

    public static void Dispatch(System.Windows.Window win, string winId, ListBox lb, string cmd, string val, Action<string> send, Action<string, Action<ImageSource>> requestIcon)
    {
        string key = winId + "|" + lb.Name;
        VirtualListHost host;
        if (!_hosts.TryGetValue(key, out host))
        {
            host = new VirtualListHost(win, winId, lb.Name, send);
            host._requestIcon = requestIcon;
            _hosts[key] = host;
        }
        host.Link(lb);
        switch (cmd)
        {
            case "VL_INIT": host.Rebuild(val); break;
            case "VL_ROW": host.SetRow(val); break;
            case "VL_FOLD": host.SetFold(val); break;
            case "VL_FF": host.SetFoldForbid(val); break;
            case "VL_MOVE": host.Move(val); break;
            case "VL_RELAYOUT": host.Relayout(); break;
            case "VL_COMMIT_ALL": host.CommitAll(); break;
            case "VL_SEL": host.SetRowSel(val); break;
        }
    }

    private VirtualListHost(System.Windows.Window win, string winId, string listName, Action<string> send)
    {
        _win = win; _winId = winId; _listName = listName; _send = send;
    }

    private void Link(ListBox lb)
    {
        if (_lb == lb) return;
        _lb = lb;
        if (_lb != null && !_hooked)
        {
            _hooked = true;
            // handledEventsToo: 按钮 Click 一旦在中途被标记 Handled，容器就收不到，
            // 表现为"某些按钮点了没反应"。右键那行一直带 true，左键这行漏了。
            _lb.AddHandler(ButtonBase.ClickEvent, new RoutedEventHandler(OnClick), true);
            _lb.AddHandler(Selector.SelectionChangedEvent, new SelectionChangedEventHandler(OnSelectionChanged));
            _lb.AddHandler(System.Windows.UIElement.LostKeyboardFocusEvent, new System.Windows.Input.KeyboardFocusChangedEventHandler(OnLostFocus));
            _lb.AddHandler(System.Windows.UIElement.MouseRightButtonUpEvent, new System.Windows.Input.MouseButtonEventHandler(OnRightUp), true);
            // 点击折叠按钮时 WPF 会 BringIntoView，把上面的模块顶走；展开/折叠禁止自动滚入视口
            _lb.RequestBringIntoView += (s, e) => { if (!_bringingRow) e.Handled = true; };
            // §11 VL 拖拽排序：行/折叠头按住拖动 → VL_DROP 回传（srcId\x1FtgtId\x1F0前|1后）
            _lb.AllowDrop = true;
            _dragArmed = false;
            // 列表层只做状态复位，不判断点到了谁：行内点击由 ListBoxItem 自己的
            // Preview 处理器（样式里的 EventSetter）负责，sender 就是那一行，
            // 不需要按坐标反查、也不需要沿树找归属。下拉浮层的选项不属于任何
            // ListBoxItem，自然就不会触发行的处理器。
            _lb.PreviewMouseLeftButtonDown += (s, e) =>
            {
                _dragArmed = false;
                _pressItem = null;
            };
            _lb.PreviewMouseMove += (s, e) =>
            {
                if (!_dragArmed || e.LeftButton != System.Windows.Input.MouseButtonState.Pressed)
                    return;
                Point pos = e.GetPosition(null);
                if (Math.Abs(pos.X - _dragStartPoint.X) < SystemParameters.MinimumHorizontalDragDistance &&
                    Math.Abs(pos.Y - _dragStartPoint.Y) < SystemParameters.MinimumVerticalDragDistance)
                    return;
                _dragArmed = false;
                VLItem vi = _pressItem;
                _pressItem = null;
                if (vi == null || vi is VListAddFold) return;
                EnsureDragUi();
                _ghostText.Text = GhostLabel(vi);
                try
                {
                    DataObject dobj = new DataObject("VLRowId", vi.Id);
                    DragDrop.DoDragDrop(_lb, dobj, DragDropEffects.Move);
                }
                catch { }
                HideDragUi();
            };
            _lb.GiveFeedback += (s, e) =>
            {
                e.UseDefaultCursors = false;
                try { Mouse.SetCursor(Cursors.Arrow); } catch { }
                EnsureDragUi();
                Point dip = CursorDip(_lb);
                if (_ghostPopup.IsOpen
                    && Math.Abs(dip.X + 18 - _ghostPopup.HorizontalOffset) < 2
                    && Math.Abs(dip.Y + 14 - _ghostPopup.VerticalOffset) < 2)
                {
                    e.Handled = true;
                    return;
                }
                _ghostPopup.HorizontalOffset = dip.X + 18;
                _ghostPopup.VerticalOffset = dip.Y + 14;
                _ghostPopup.IsOpen = true;
                e.Handled = true;
            };
            _lb.DragOver += (s, e) =>
            {
                if (!e.Data.GetDataPresent("VLRowId")) return;
                e.Effects = DragDropEffects.Move;
                ListBoxItem target = GetItemUnderMouse(_lb, e.GetPosition(_lb));
                if (target == null || target.DataContext is VListAddFold)
                {
                    e.Handled = true;
                    return;
                }
                ShowInsertMarker(target, InsertBefore(target, e.GetPosition(target).Y));
                e.Handled = true;
            };
            _lb.DragLeave += (s, e) =>
            {
                Point p = e.GetPosition(_lb);
                if (p.X < 0 || p.Y < 0 || p.X >= _lb.ActualWidth || p.Y >= _lb.ActualHeight)
                    HideInsertMarker();
            };
            _lb.Drop += (s, e) =>
            {
                if (!e.Data.GetDataPresent("VLRowId"))
                {
                    HideDragUi();
                    return;
                }
                string srcId = (string)e.Data.GetData("VLRowId");
                ListBoxItem target = GetItemUnderMouse(_lb, e.GetPosition(_lb));
                ListBoxItem markerTarget = _insertTarget;
                bool markerBefore = _insertBefore;
                bool before = ReferenceEquals(target, markerTarget)
                    ? markerBefore
                    : (target != null && InsertBefore(target, e.GetPosition(target).Y));
                HideDragUi();
                if (target == null && markerTarget != null)
                {
                    target = markerTarget;
                    before = markerBefore;
                }
                if (target == null) return;
                VLItem tvi = target.DataContext as VLItem;
                if (tvi == null) return;
                if (tvi.Id == srcId)
                {
                    object srcObj;
                    if (!_byId.TryGetValue(srcId, out srcObj)) return;
                    int si = _items.IndexOf(srcObj);
                    if (si < 0) return;
                    int ni = before ? si - 1 : si + 1;
                    if (ni < 0 || ni >= _items.Count) return;
                    VLItem nb = _items[ni] as VLItem;
                    if (nb == null || nb is VListAddFold) return;
                    tvi = nb;
                    before = !before;
                }
                if (tvi is VListAddFold)
                    before = false;
                SendDrop(srcId, tvi.Id, before);
                e.Handled = true;
            };
            _lb.ItemTemplateSelector = new VLTemplateSelector(_win);
            // 容器模板剥成裸 ContentPresenter：SelectionMode=Single 仅为合法值，实际无选中高亮/键盘焦点
            var lbiStyle = new System.Windows.Style(typeof(System.Windows.Controls.ListBoxItem));
            lbiStyle.Setters.Add(new System.Windows.Setter(System.Windows.Controls.ListBoxItem.FocusableProperty, false));
            lbiStyle.Setters.Add(new System.Windows.Setter(System.Windows.Controls.ListBoxItem.MarginProperty, new Thickness(0)));
            lbiStyle.Setters.Add(new System.Windows.Setter(System.Windows.Controls.ListBoxItem.PaddingProperty, new Thickness(0)));
            lbiStyle.Setters.Add(new System.Windows.Setter(System.Windows.UIElement.ClipToBoundsProperty, false));
            lbiStyle.Setters.Add(new System.Windows.Setter(System.Windows.FrameworkElement.UseLayoutRoundingProperty, false));
            lbiStyle.Setters.Add(new System.Windows.Setter(System.Windows.Controls.ListBoxItem.HorizontalContentAlignmentProperty, HorizontalAlignment.Stretch));
            var lbiFactory = new System.Windows.FrameworkElementFactory(typeof(System.Windows.Controls.ContentPresenter));
            lbiFactory.SetValue(System.Windows.Controls.ContentPresenter.HorizontalAlignmentProperty, HorizontalAlignment.Stretch);
            var lbiTemplate = new System.Windows.Controls.ControlTemplate(typeof(System.Windows.Controls.ListBoxItem))
            { VisualTree = lbiFactory };
            lbiStyle.Setters.Add(new System.Windows.Setter(System.Windows.Controls.ListBoxItem.TemplateProperty, lbiTemplate));
            // 行自己的按下事件：sender 就是这一行，不用按坐标反查、也不用沿树找归属。
            // 下拉浮层的选项不属于任何 ListBoxItem，因此不会被当成"点了某一行"。
            var rowDown = new System.Windows.EventSetter();
            rowDown.Event = System.Windows.UIElement.PreviewMouseLeftButtonDownEvent;
            rowDown.Handler = new System.Windows.Input.MouseButtonEventHandler(OnRowPreviewDown);
            lbiStyle.Setters.Add(rowDown);
            _lb.ItemContainerStyle = lbiStyle;
            // 首次 VL_INIT 通常发生在窗口 Show 前，ListBox 的实际视口尚未确定。
            // 等 Loaded 后再做一轮重排，避免语音宏首帧沿用折叠前的行宽/行高；
            // 用户折叠再展开之所以能恢复，正是因为那条路径会触发同样的 Reset。
            _lb.Loaded += (s, e) => QueueInitialRelayout();
            // 吸顶折叠头 overlay（VLSticky_<t>）：惰性查找 + 复用 RmtFoldHeader 模板 + 同一套事件回传
            EnsureSticky();
        }
    }

    // 惰性查找 overlay：视觉树未加载时找不到，窗口 Loaded 后重试；滚动/结构操作也触发
    private void EnsureSticky()
    {
        if (_sticky != null || _win == null) return;
        string sn = _listName.Replace("FoldList_", "VLSticky_"); // FoldList_1 → VLSticky_1
        _sticky = FindControlByName(_win, sn) as System.Windows.Controls.ContentControl;
        if (_sticky == null)
            _sticky = _win.FindName(sn) as System.Windows.Controls.ContentControl;
        if (_sticky == null && !_win.IsLoaded)
        {
            // 窗口未加载完：VL_INIT 可能早于视觉树就绪，Loaded 后重试一次并立即算吸顶
            _win.Loaded += (s, e) => { EnsureSticky(); UpdateSticky(); };
            return;
        }
        if (_sticky != null)
        {
            // 与 ListBoxItem 一致：内容拉满；右侧边距在 UpdateSticky 里按滚动条同步。
            _sticky.HorizontalContentAlignment = HorizontalAlignment.Stretch;
            _sticky.VerticalContentAlignment = VerticalAlignment.Stretch;
            _sticky.ContentTemplate = FoldHeaderTemplate();
            _sticky.RenderTransform = _stickyShift;
            _sticky.SizeChanged += (s, e) => UpdateSticky();
            _sticky.AddHandler(ButtonBase.ClickEvent, new RoutedEventHandler(OnClick));
            _sticky.AddHandler(System.Windows.UIElement.LostKeyboardFocusEvent, new System.Windows.Input.KeyboardFocusChangedEventHandler(OnLostFocus));
            _sticky.AddHandler(System.Windows.UIElement.MouseRightButtonUpEvent, new System.Windows.Input.MouseButtonEventHandler(OnRightUp), true);
            _sticky.AddHandler(Selector.SelectionChangedEvent, new SelectionChangedEventHandler(OnSelectionChanged));
            SyncStickyMargin();
        }
    }

    private System.Windows.DataTemplate FoldHeaderTemplate()
    {
        object r = _win.FindResource("RmtFoldHeader");
        return r as System.Windows.DataTemplate;
    }

    // ---- 结构命令 ----

    private void Rebuild(string val)
    {
        double keepOff = CaptureScroll();
        _byId.Clear();
        var newItems = new System.Collections.Generic.List<object>();
        VListFold inFold = null;
        string[] lines = val.Split('\x1E');
        foreach (string line in lines)
        {
            if (line.Length == 0) continue;
            string[] f = line.Split('\x1F');
            if (f.Length == 0 || f[0].Length == 0) continue;
            if (f[0][0] == 'T')
            {
                // 表类型标志行：T<t>_0\x1FtkBtnEn\x1FtkTypeEn\x1FloopEn\x1FfoldTKTypeEn
                _tkBtnEn = f.Length > 1 && f[1] == "1";
                _tkTypeEn = f.Length > 2 && f[2] == "1";
                _loopEn = f.Length > 3 && f[3] == "1";
                _foldTKTypeEn = f.Length > 4 && f[4] == "1";
                continue;
            }
            if (f[0][0] == 'A')
            {
                VListAddFold add = new VListAddFold();
                add.Id = f[0];
                _byId[add.Id] = add;
                newItems.Add(add);
                continue;
            }
            if (f[0][0] == 'F')
            {
                VListFold fo = new VListFold();
                fo.Id = f[0];
                fo.FoldRemark = f.Length > 1 ? f[1] : "";
                fo.FoldFront = f.Length > 2 ? f[2] : "";
                fo.FoldForbid = f.Length > 3 && f[3] == "1";
                fo.FoldTKType = f.Length > 4 ? ParseInt(f[4]) : 0;
                fo.FoldTK = f.Length > 5 ? f[5] : "";
                fo.Folded = f.Length > 6 && f[6] == "1";
                fo.ShowTKRow = f.Length > 7 && f[7] == "1";
                fo.FoldTKStr = f.Length > 8 ? f[8] : fo.FoldTK;
                fo.ShowFront = f.Length <= 9 || f[9] != "0";
                fo.FoldTKTypeEnabled = _foldTKTypeEn;
                fo.FoldSource = f.Length > 10 ? ParseInt(f[10]) : 0;
                fo.FoldTriggerText = f.Length > 11 ? f[11] : fo.FoldTKStr;
                fo.FoldKind = f.Length > 12 ? ParseInt(f[12]) : 0;
                fo.FoldKindEnabled = f.Length > 15 && f[15] == "1";
                if (f.Length > 12) fo.FoldTKTypeEnabled = fo.FoldKind != 2;
                fo.FoldKindLabel = f.Length > 13 ? f[13] : "";
                fo.FoldKindGlyph = f.Length > 14 && f[14].Length > 0 ? f[14] : "\uE8C9";
                _byId[fo.Id] = fo;
                newItems.Add(fo);
                inFold = fo.Folded ? fo : null; // 折叠态 fold 吸收入后续行
            }
            else if (inFold != null)
            {
                VListRow r = ParseRow(f);
                // 种类码来自行本身；只有旧协议（无种类码）才回落到页签级标志
                if (f.Length <= 27) {
                    r.TKBtnEnabled = _tkBtnEn;
                    if (r.Source < 0) { r.TKTypeEnabled = _tkTypeEn; r.LoopEnabled = _loopEn; }
                }
                _byId[r.Id] = r;
                inFold.ChildRows.Add(r);
            }
            else
            {
                VListRow r = ParseRow(f);
                if (f.Length <= 27) {
                    r.TKBtnEnabled = _tkBtnEn;
                    if (r.Source < 0) { r.TKTypeEnabled = _tkTypeEn; r.LoopEnabled = _loopEn; }
                }
                _byId[r.Id] = r;
                newItems.Add(r);
            }
        }
        MarkFoldRowFlags(newItems);
        if (_lb == null)
            return;
        // 结构未变（同模块内拖拽换位）：就地写回已有 VM，不 Reset、不重建容器，避免抖动和首帧底边丢失
        if (_items.Count > 0 && SameShape(_items, newItems))
        {
            AdoptItems(_items, newItems);
            ApplyRowSel();
            return;
        }
        ApplyReset(newItems, keepOff);
        ApplyRowSel();
        _stickyFold = null;
        QueueInitialRelayout();
    }

    // 最大化后仅重测已生成的行，保留容器、焦点和滚动位置。
    private void Relayout()
    {
        if (_lb == null || !_lb.IsLoaded || _items.Count == 0)
            return;
        var panel = BridgeUtil.FindVisualChild<System.Windows.Controls.VirtualizingStackPanel>(_lb);
        if (panel != null)
        {
            foreach (System.Windows.UIElement row in panel.Children)
                row.InvalidateMeasure();
            panel.InvalidateMeasure();
        }
        QueueInitialRelayout();
    }

    private void QueueInitialRelayout()
    {
        if (_lb == null || _items.Count == 0 || _initialRelayoutQueued)
            return;
        _initialRelayoutQueued = true;
        _lb.Dispatcher.BeginInvoke(System.Windows.Threading.DispatcherPriority.Loaded, new System.Action(() =>
        {
            _initialRelayoutQueued = false;
            if (_lb == null || !_lb.IsLoaded || _items.Count == 0)
                return;
            _lb.InvalidateMeasure();
            _lb.UpdateLayout();
            UpdateSticky();
        }));
    }

    private void ApplyReset(System.Collections.Generic.IList<object> newItems, double keepOff)
    {
        _suppressChange = true;
        _items.ResetTo(newItems);
        if (_lb == null)
        {
            _suppressChange = false;
            return;
        }
        if (_lb.ItemsSource != _items)
            _lb.ItemsSource = _items;
        RestoreScroll(keepOff);
        _lb.Dispatcher.BeginInvoke(System.Windows.Threading.DispatcherPriority.Loaded, new System.Action(() =>
        {
            _suppressChange = false;
            RestoreScroll(keepOff);
            UpdateSticky();
        }));
    }

    private static bool SameShape(System.Collections.Generic.IList<object> a, System.Collections.Generic.IList<object> b)
    {
        if (a.Count != b.Count)
            return false;
        for (int i = 0; i < a.Count; i++)
        {
            if (a[i].GetType() != b[i].GetType())
                return false;
        }
        return true;
    }

    private void AdoptItems(VListCollection dst, System.Collections.Generic.List<object> src)
    {
        _byId.Clear();
        for (int i = 0; i < dst.Count; i++)
        {
            AdoptOne(dst[i], src[i]);
            VLItem vi = dst[i] as VLItem;
            if (vi != null && !string.IsNullOrEmpty(vi.Id))
                _byId[vi.Id] = dst[i];
            VListFold fo = dst[i] as VListFold;
            if (fo != null)
            {
                for (int c = 0; c < fo.ChildRows.Count; c++)
                {
                    if (!string.IsNullOrEmpty(fo.ChildRows[c].Id))
                        _byId[fo.ChildRows[c].Id] = fo.ChildRows[c];
                }
            }
        }
    }

    private static void AdoptOne(object dst, object src)
    {
        VListRow dr = dst as VListRow, sr = src as VListRow;
        if (dr != null && sr != null)
        {
            dr.Id = sr.Id;
            dr.Remark = sr.Remark;
            dr.TKStr = sr.TKStr;
            dr.TKType = sr.TKType;
            dr.Kind = sr.Kind;
            dr.Source = sr.Source;
            dr.SourceGlyph = sr.SourceGlyph;
            dr.LegacyEntriesVis = sr.LegacyEntriesVis;
            dr.MouseEntryVis = sr.MouseEntryVis;
            dr.TouchEntryVis = sr.TouchEntryVis;
            dr.LoopText = sr.LoopText;
            dr.Forbid = sr.Forbid;
            dr.ColorHex = sr.ColorHex;
            dr.SeqNo = sr.SeqNo;
            dr.TKBtnEnabled = sr.TKBtnEnabled;
            dr.TKTypeEnabled = sr.TKTypeEnabled;
            dr.LoopEnabled = sr.LoopEnabled;
            dr.IsAltRow = sr.IsAltRow;
            dr.IsAltFold = sr.IsAltFold;
            dr.IsLastInFold = sr.IsLastInFold;
            dr.IsLastModule = sr.IsLastModule;
            dr.EditKind = sr.EditKind;
            dr.EditPreview = sr.EditPreview;
            dr.FoldForbid = sr.FoldForbid;
            dr.NetHelpVis = sr.NetHelpVis;
            dr.NetTypeVis = sr.NetTypeVis;
            dr.KeyInputVis = sr.KeyInputVis;
            dr.ImageConfigVis = sr.ImageConfigVis;
            dr.ConfigEditorVis = sr.ConfigEditorVis;
            dr.GestureEditorVis = sr.GestureEditorVis;
            dr.HasConfigImage = sr.HasConfigImage;
            dr.ConfigImagePath = sr.ConfigImagePath;
            dr.TimingConfigVis = sr.TimingConfigVis;
            dr.HasTimingConfig = sr.HasTimingConfig;
            dr.TKTextVis = sr.TKTextVis;
            dr.TKGlyphVis = sr.TKGlyphVis;
            dr.PhotoVis = sr.PhotoVis;
            dr.TKThumbVis = sr.TKThumbVis;
            dr.ClockVis = sr.ClockVis;
            dr.TimerVis = sr.TimerVis;
            dr.Gesture = sr.Gesture;
            FillSelMark(dr);
            return;
        }
        VListFold df = dst as VListFold, sf = src as VListFold;
        if (df != null && sf != null)
        {
            df.Id = sf.Id;
            df.FoldRemark = sf.FoldRemark;
            df.FoldFront = sf.FoldFront;
            df.FoldForbid = sf.FoldForbid;
            df.FoldTKType = sf.FoldTKType;
            df.FoldTK = sf.FoldTK;
            df.FoldTKStr = sf.FoldTKStr;
            df.Folded = sf.Folded;
            df.HasBody = sf.HasBody;
            df.IsLastInFold = sf.IsLastInFold;
            df.IsFirstFold = sf.IsFirstFold;
            df.IsLastFold = sf.IsLastFold;
            df.IsAltFold = sf.IsAltFold;
            df.ShowTKRow = sf.ShowTKRow;
            df.ShowFront = sf.ShowFront;
            df.FoldTKTypeEnabled = sf.FoldTKTypeEnabled;
            df.FoldSource = sf.FoldSource;
            df.FoldKind = sf.FoldKind;
            df.FoldKindEnabled = sf.FoldKindEnabled;
            df.FoldKindLabel = sf.FoldKindLabel;
            df.FoldKindGlyph = sf.FoldKindGlyph;
            df.FoldTriggerText = sf.FoldTriggerText;
            df.ChildRows = sf.ChildRows;
            return;
        }
        VListAddFold da = dst as VListAddFold, sa = src as VListAddFold;
        if (da != null && sa != null)
            da.Id = sa.Id;
    }

    private void SetRow(string val)
    {
        string[] f = val.Split('\x1F');
        if (f.Length < 2) return;
        object o;
        if (!_byId.TryGetValue(f[0], out o)) return;
        VListRow r = o as VListRow;
        if (r == null) return;
        if (f.Length > 1) r.Remark = f[1];
        if (f.Length > 2) r.TKStr = f[2];
        if (f.Length > 3) r.TKType = ParseInt(f[3]);
        if (f.Length > 4) r.LoopText = f[4];
        if (f.Length > 5) r.Forbid = f[5] == "1";
        if (f.Length > 6) r.ColorHex = f[6];
        if (f.Length > 7) r.SeqNo = f[7];
        if (f.Length > 8) r.EditKind = f[8];
        // 扩展位：f[9]=网络宏，f[10]=菜单宏/UI宏图片配置列，f[11]=已配置图片，f[12]=缩略图路径，f[13]=定时宏，f[14]=已保存定时。
        ApplyRowConfigFlags(r, f);
    }

    private void SetFold(string val)
    {
        string[] f = val.Split('\x1F');
        if (f.Length < 2) return;
        object o;
        if (!_byId.TryGetValue(f[0], out o)) return;
        VListFold fo = o as VListFold;
        if (fo == null) return;
        bool fold = f[1] == "1";
        var newItems = new System.Collections.Generic.List<object>(_items.Count);
        if (fold && !fo.Folded)
        {
            fo.ChildRows.Clear();
            bool absorbing = false;
            foreach (object it in _items)
            {
                if (ReferenceEquals(it, fo)) { newItems.Add(fo); absorbing = true; }
                else if (absorbing && it is VListRow)
                {
                    VListRow r = (VListRow)it;
                    fo.ChildRows.Add(r);
                    _byId.Remove(r.Id);
                }
                else
                {
                    if (absorbing && !(it is VListRow)) absorbing = false; // 遇下一折叠头停止吸收
                    newItems.Add(it);
                }
            }
            fo.Folded = true;
        }
        else if (!fold && fo.Folded)
        {
            foreach (object it in _items)
            {
                newItems.Add(it);
                if (ReferenceEquals(it, fo))
                {
                    foreach (VListRow r in fo.ChildRows)
                    {
                        newItems.Add(r);
                        _byId[r.Id] = r;
                    }
                }
            }
            fo.ChildRows.Clear();
            fo.Folded = false;
        }
        else
        {
            return; // 已是目标态
        }
        MarkFoldRowFlags(newItems);
        double keepOff = CaptureScroll();
        ApplyReset(newItems, keepOff);
        ApplyRowSel();
    }

    private void SetRowSel(string id)
    {
        _rowSelId = id ?? "";
        ApplyRowSel();
        if (string.IsNullOrEmpty(id) || _lb == null) return;
        object o;
        if (!_byId.TryGetValue(id, out o)) return;
        if (!_items.Contains(o)) return;
        // 让虚拟面板定位变高行，不将行号当作像素偏移。只放行主动定位。
        _bringingRow = true;
        try { _lb.ScrollIntoView(o); }
        finally { _bringingRow = false; }
        _lb.Dispatcher.BeginInvoke(System.Windows.Threading.DispatcherPriority.Loaded, new Action(() =>
        {
            if (_rowSelId != id || _lb == null || !_lb.IsVisible) return;
            var row = _lb.ItemContainerGenerator.ContainerFromItem(o) as ListBoxItem;
            if (row == null || _sv == null) return;
            UpdateSticky();
            double top = row.TranslatePoint(new Point(), _sv).Y;
            double cover = _stickyFold != null ? _sticky.ActualHeight + _stickyShift.Y : 0;
            if (top < cover)
                _sv.ScrollToVerticalOffset(_sv.VerticalOffset + top - cover);
        }));
    }

    private void ApplyRowSel()
    {
        string id = _rowSelId ?? "";
        foreach (var kv in _byId)
        {
            VListRow r = kv.Value as VListRow;
            if (r != null)
                r.RowSel = (id.Length > 0 && r.Id == id);
            VListFold fo = kv.Value as VListFold;
            if (fo != null)
            {
                foreach (VListRow cr in fo.ChildRows)
                    cr.RowSel = (id.Length > 0 && cr.Id == id);
            }
        }
    }

    // 模块禁用态增量刷新（避免 VL_INIT 全量重建导致虚拟行字号未再经 ApplyFonts 缩小）
    private void SetFoldForbid(string val)
    {
        string[] f = val.Split('\x1F');
        if (f.Length < 2) return;
        object o;
        if (!_byId.TryGetValue(f[0], out o)) return;
        VListFold fo = o as VListFold;
        if (fo == null) return;
        fo.FoldForbid = f[1] == "1";
        ApplyFoldForbidToRows(fo);
    }

    private void ApplyFoldForbidToRows(VListFold fo)
    {
        bool on = fo.FoldForbid;
        foreach (VListRow r in fo.ChildRows)
            r.FoldForbid = on;
        bool after = false;
        foreach (object it in _items)
        {
            if (ReferenceEquals(it, fo))
            {
                after = true;
                continue;
            }
            if (!after)
                continue;
            VListRow r = it as VListRow;
            if (r == null)
                break;
            r.FoldForbid = on;
        }
    }

    private void Move(string val)
    {
        string[] f = val.Split('\x1F');
        if (f.Length < 2) return;
        object a, b;
        if (!_byId.TryGetValue(f[0], out a) || !_byId.TryGetValue(f[1], out b)) return;
        int ia = _items.IndexOf(a), ib = _items.IndexOf(b);
        if (ia < 0 || ib < 0) return;
        object tmp = _items[ia];
        _items[ia] = _items[ib];
        _items[ib] = tmp;
        // 槽位交换后对象跟随新位置：Id/SeqNo 必须同步交换，否则后续 VL_ROW 按 Id
        // 命中旧位置对象、把内容写回原槽位（现象：序号动了、内容没动），且 _byId 失配。
        string tmpId = ((VLItem)a).Id;
        ((VLItem)a).Id = ((VLItem)b).Id;
        ((VLItem)b).Id = tmpId;
        _byId.Remove(f[0]); _byId.Remove(f[1]);
        _byId[((VLItem)a).Id] = a;
        _byId[((VLItem)b).Id] = b;
        VListRow ra = a as VListRow, rb = b as VListRow;
        if (ra != null && rb != null)
        {
            string tmpSeq = ra.SeqNo;
            ra.SeqNo = rb.SeqNo;
            rb.SeqNo = tmpSeq;
        }
        MarkFoldRowFlags(_items);
        ApplyRowSel();
    }

    // ---- 容器级事件路由 ----

    // 事件源是否在本行的可视子树内。下拉弹层挂在独立的 PopupRoot 上，
    // 事件虽会被路由回宿主行，但沿可视树向上走不到这一行 —— 借此把它和"点行"区分开。
    private static bool IsSourceInRow(DependencyObject row, DependencyObject src)
    {
        DependencyObject d = src;
        while (d != null)
        {
            if (ReferenceEquals(d, row))
                return true;
            d = BridgeUtil.SafeGetParent(d);
        }
        return false;
    }

    // 行的按下处理：sender 就是被按下的 ListBoxItem，数据从它自己的 DataContext 取，
    // 不做坐标命中、也不沿树反查归属。下拉浮层的选项不属于任何 ListBoxItem，
    // 所以永远不会被当成"点了某一行"。
    // 这里剩下的判断只有"按在行内的哪个控件上"（按钮/输入框/下拉框），与行归属无关。
    private void OnRowPreviewDown(object sender, System.Windows.Input.MouseButtonEventArgs e)
    {
        _dragArmed = false;
        _pressItem = null;
        ListBoxItem li = sender as ListBoxItem;
        if (li == null) return;
        VLItem vi = li.DataContext as VLItem;
        if (vi == null) return;
        // 下拉弹层里的点击也会被路由到宿主行（事件源在 PopupRoot 那棵树里）。
        // 那不是"点了这一行"——用户点的是弹层选项，直接忽略。
        if (!IsSourceInRow(li, e.OriginalSource as DependencyObject))
            return;

        bool fromHandle = false;
        bool interactive = false;
        DependencyObject d = e.OriginalSource as DependencyObject;
        while (d != null && !ReferenceEquals(d, li))
        {
            FrameworkElement el = d as FrameworkElement;
            if (el != null && (el.Tag as string) == "DragHandle")
            {
                fromHandle = true;   // 按在拖拽手柄上：不选中，直接准备拖动
                break;
            }
            if (d is ButtonBase || d is TextBox || d is ComboBox || d is CheckBox || d is ScrollBar)
            {
                interactive = true;
                break;
            }
            d = BridgeUtil.SafeGetParent(d);
        }

        if (vi is VListRow)
        {
            if (!interactive)
                SendClick(vi.Id, e.ClickCount >= 2 ? "SelectDbl" : "Select");
            else if (d is TextBox || d is ComboBox)
                SendClick(vi.Id, "Field");
        }
        if (interactive && !fromHandle)
            return;
        if (!fromHandle && !(vi is VListFold))
            return;
        _dragStartPoint = e.GetPosition(null);
        _pressItem = vi;
        _dragArmed = true;
    }

    private void OnClick(object sender, RoutedEventArgs e)
    {
        if (_suppressCommit) return;
        FrameworkElement fe = FindTagged(e.OriginalSource as FrameworkElement);
        if (fe == null) return;
        string tag = (string)fe.Tag;
        VLItem item = fe.DataContext as VLItem;
        if (item == null) return;
        if (tag == "Forbid" || tag == "FoldForbid")
        {
            CheckBox cb = fe as CheckBox;
            if (cb != null)
            {
                SendChange(item.Id, tag, cb.IsChecked == true ? "1" : "0");
                return;
            }
        }
        SendClick(item.Id, tag);
    }

    private void OnRightUp(object sender, System.Windows.Input.MouseButtonEventArgs e)
    {
        FrameworkElement fe = FindTagged(e.OriginalSource as FrameworkElement);
        if (fe == null) return;
        string tag = (string)fe.Tag;
        if (tag != "TKBtn" && tag != "FoldFront") return; // 仅触发键按钮支持右键自定义
        VLItem item = fe.DataContext as VLItem;
        if (item == null) return;
        SendClick(item.Id, tag + "R");
    }

    private void OnSelectionChanged(object sender, SelectionChangedEventArgs e)
    {
        if (_suppressCommit || _suppressChange) return;
        ComboBox cb = e.OriginalSource as ComboBox;
        if (cb == null) return;
        string tag = cb.Tag as string;
        if (tag != "TKType" && tag != "FoldTKType" && tag != "Source" && tag != "FoldSource" && tag != "FoldKind") return;
        VLItem item = cb.DataContext as VLItem;
        if (item == null) return;
        // 容器首次绑定、滚动新建容器时，WPF 会补发一次"选中变化"：值没变，它照样报。
        // 这类事件没有用户参与——下拉没展开、焦点不在它身上、鼠标也不在它上面。
        // 真实选择（鼠标点选项或键盘改值）一定满足三者之一。
        if (!cb.IsDropDownOpen && !cb.IsKeyboardFocusWithin && !cb.IsMouseOver)
            return;
        SendChange(item.Id, tag, cb.SelectedIndex.ToString());
    }

    private void OnLostFocus(object sender, System.Windows.Input.KeyboardFocusChangedEventArgs e)
    {
        if (_suppressCommit || _suppressChange) return;
        TextBox tb = e.OriginalSource as TextBox;
        ComboBox cb = e.OriginalSource as ComboBox;
        if (tb == null && cb == null) return;
        FrameworkElement fe = FindTagged(e.OriginalSource as FrameworkElement);
        if (fe == null) return;
        string tag = (string)fe.Tag;
        if (tag != "Remark" && tag != "Loop" && tag != "FoldRemark" && tag != "FoldFront" && tag != "FoldTK") return;
        VLItem item = fe.DataContext as VLItem;
        if (item == null) return;
        SendChange(item.Id, tag, tb != null ? tb.Text : cb.Text);
    }

    // e.OriginalSource 可能是控件内部元素（TextBlock/Run/ContentPresenter），向上找最近带 Tag 的祖先
    private static FrameworkElement FindTagged(FrameworkElement fe)
    {
        DependencyObject d = fe;
        while (d != null)
        {
            FrameworkElement el = d as FrameworkElement;
            if (el != null && el.Tag is string && ((string)el.Tag).Length > 0)
                return el;
            d = BridgeUtil.SafeGetParent(d);
        }
        return null;
    }

    // ---- 回传与兜底提交 ----

    private void SendClick(string id, string action)
    {
        _send("EVENT|" + _winId + "|" + _listName + "|VL_CLICK|" + BridgeUtil.LengthPrefix(id + "\x1F" + action));
    }

    private void SendChange(string id, string field, string value)
    {
        _send("EVENT|" + _winId + "|" + _listName + "|VL_CHANGE|" + BridgeUtil.LengthPrefix(id + "\x1F" + field + "\x1F" + value));
    }

    // §11 拖拽落点回传：VL_DROP|srcId\x1FtgtId\x1F0(前)/1(后)
    private void SendDrop(string srcId, string tgtId, bool before)
    {
        _send("EVENT|" + _winId + "|" + _listName + "|VL_DROP|" + BridgeUtil.LengthPrefix(srcId + "\x1F" + tgtId + "\x1F" + (before ? "0" : "1")));
    }

    private void CommitAll()
    {
        if (_lb == null) return;
        _suppressCommit = true;
        try
        {
            var sb = new System.Text.StringBuilder();
            int n = 0;
            foreach (object o in _items)
            {
                if (o is VListRow)
                {
                    VListRow r = (VListRow)o;
                    AppendCommit(sb, ref n, r, "Remark", r.Remark);
                    AppendCommit(sb, ref n, r, "TKType", r.TKType.ToString());
                    AppendCommit(sb, ref n, r, "Loop", r.LoopText);
                    AppendCommit(sb, ref n, r, "Forbid", r.Forbid ? "1" : "0");
                }
                else
                {
                    VListFold fo = (VListFold)o;
                    AppendCommit(sb, ref n, fo, "FoldRemark", fo.FoldRemark);
                    AppendCommit(sb, ref n, fo, "FoldFront", fo.FoldFront);
                    AppendCommit(sb, ref n, fo, "FoldTK", fo.FoldTK);
                    AppendCommit(sb, ref n, fo, "FoldForbid", fo.FoldForbid ? "1" : "0");
                }
            }
            if (n == 0) return;
            _send("EVENT|" + _winId + "|" + _listName + "|VL_COMMIT_ALL|\n" + sb.ToString());
        }
        finally { _suppressCommit = false; }
    }

    private void AppendCommit(System.Text.StringBuilder sb, ref int n, VLItem item, string field, string value)
    {
        if (sb.Length > 0) sb.Append('\n');
        sb.Append(n).Append('=').Append(BridgeUtil.LengthPrefix(item.Id + "\x1F" + field + "\x1F" + value));
        n++;
    }

    // ---- 视口锚定 ----

    private double CaptureScroll()
    {
        if (_lb == null) return 0;
        System.Windows.Controls.ScrollViewer sv = BridgeUtil.FindVisualChild<System.Windows.Controls.ScrollViewer>(_lb);
        return sv != null ? sv.VerticalOffset : 0;
    }

    private void RestoreScroll(double off)
    {
        if (_lb == null) return;
        System.Windows.Controls.ScrollViewer sv = BridgeUtil.FindVisualChild<System.Windows.Controls.ScrollViewer>(_lb);
        if (sv != null)
            sv.ScrollToVerticalOffset(off);
    }

    // ---- 吸顶折叠头（sticky fold header） ----
    // 模块头随滚动滑出视口时，overlay 把它钉在列表顶部；模块头仍完整可见时取消钉。
    // overlay 叠在 ListBox 外，宽度含滚动条列；右侧让出 ScrollBarWidth，左右才与行对齐。
    private void UpdateSticky()
    {
        if (_lb == null) return;
        EnsureSticky();
        if (_sticky == null) return;
        try
        {
            if (_sv == null)
            {
                _sv = BridgeUtil.FindVisualChild<System.Windows.Controls.ScrollViewer>(_lb);
                if (_sv != null)
                    _sv.ScrollChanged += (s, e) => UpdateSticky();
            }
            SyncStickyMargin();
            // 缓存的屏外容器同样 IsVisible；用实际坐标找视口顶行，兼容不同高度。
            if (_sv == null) return;
            var panel = BridgeUtil.FindVisualChild<VirtualizingStackPanel>(_sv);
            if (panel == null) return;
            VListFold pin = null;
            double nextTop = double.PositiveInfinity;
            foreach (UIElement child in panel.Children)
            {
                var row = child as ListBoxItem;
                if (row == null || row.ActualHeight <= 0) continue;
                double y = row.TranslatePoint(new Point(), _sv).Y;
                if (y + row.ActualHeight <= 0) continue;
                if (pin != null && y >= _sticky.ActualHeight) break;
                int first = _lb.ItemContainerGenerator.IndexFromContainer(row);
                if (first < 0 || first >= _items.Count) continue;
                if (pin != null)
                {
                    if (_items[first] is VListRow) continue;
                    nextTop = y;
                    break;
                }
                if (_items[first] is VListAddFold || (_items[first] is VListFold && y >= -0.5))
                    break;
                for (int i = first; i >= 0; --i)
                    if ((pin = _items[i] as VListFold) != null) break;
                if (pin == null || pin.Folded) break;
            }
            // 已折叠模块没有可见子行，不能让它的吸顶副本挡住下一模块。
            SetStickyFold(pin != null && pin.Folded ? null : pin);
            // 下一模块进入吸顶区时，上一标题随列表移出。裁掉越过视口顶部的部分。
            double height = _sticky.ActualHeight;
            double shift = Math.Min(0, nextTop - height);
            _stickyShift.Y = shift;
            if (shift < 0)
            {
                _stickyClip.Rect = new Rect(0, -shift, _sticky.ActualWidth, Math.Max(0, height + shift));
                _sticky.Clip = _stickyClip;
            }
            else if (_sticky.Clip != null)
                _sticky.Clip = null;
        }
        catch { }
    }

    private void SyncStickyMargin()
    {
        if (_sticky == null) return;
        double sb = 0;
        if (_sv != null && _sv.ComputedVerticalScrollBarVisibility == System.Windows.Visibility.Visible)
        {
            object w = _win != null ? _win.TryFindResource("ScrollBarWidth") : null;
            if (w is double)
                sb = (double)w;
            else
                sb = 8;
        }
        Thickness m = _sticky.Margin;
        if (m.Left != 0 || m.Top != 0 || m.Right != sb || m.Bottom != 0)
            _sticky.Margin = new Thickness(0, 0, sb, 0);
    }

    private void SetStickyFold(VListFold fo)
    {
        if (ReferenceEquals(fo, _stickyFold)) return;
        _stickyFold = fo;
        if (fo == null)
        {
            _sticky.Content = null;
            _sticky.Visibility = System.Windows.Visibility.Collapsed;
        }
        else
        {
            SyncStickyMargin();
            _sticky.Content = fo;
            _sticky.Visibility = System.Windows.Visibility.Visible;
        }
    }

    // 深搜按 Name 找控件（VLSticky overlay 不在命名作用域，FindName 取不到）
    private static System.Windows.FrameworkElement FindControlByName(DependencyObject parent, string name)
    {
        System.Windows.FrameworkElement fe = parent as System.Windows.FrameworkElement;
        if (fe != null && fe.Name == name) return fe;
        int n = System.Windows.Media.VisualTreeHelper.GetChildrenCount(parent);
        for (int i = 0; i < n; i++)
        {
            System.Windows.FrameworkElement r = FindControlByName(System.Windows.Media.VisualTreeHelper.GetChild(parent, i), name);
            if (r != null) return r;
        }
        return null;
    }

    // §11 拖拽目标行命中：光标下最近的 ListBoxItem；行间隙未命中时取最近项，避免插入线闪烁
    private ListBoxItem GetItemUnderMouse(ListBox lb, Point p)
    {
        System.Windows.Media.HitTestResult hit = System.Windows.Media.VisualTreeHelper.HitTest(lb, p);
        if (hit != null)
        {
            DependencyObject depObj = hit.VisualHit;
            while (depObj != null && !(depObj is ListBoxItem))
                depObj = System.Windows.Media.VisualTreeHelper.GetParent(depObj);
            ListBoxItem direct = depObj as ListBoxItem;
            if (direct != null) return direct;
        }
        var gen = lb.ItemContainerGenerator;
        ListBoxItem best = null;
        double bestDist = double.MaxValue;
        int n = _items != null ? _items.Count : 0;
        for (int i = 0; i < n; i++)
        {
            ListBoxItem c = gen.ContainerFromIndex(i) as ListBoxItem;
            if (c == null || !c.IsVisible) continue;
            Point tl = c.TranslatePoint(new Point(0, 0), lb);
            double top = tl.Y, bottom = tl.Y + c.ActualHeight;
            if (p.Y >= top && p.Y <= bottom)
                return c;
            double dist = p.Y < top ? top - p.Y : p.Y - bottom;
            if (dist < bestDist)
            {
                bestDist = dist;
                best = c;
            }
        }
        return bestDist < 16 ? best : null;
    }

    private bool InsertBefore(ListBoxItem target, double y)
    {
        double h = Math.Max(1, target.ActualHeight);
        if (ReferenceEquals(target, _insertTarget) && _insertPopup != null && _insertPopup.IsOpen)
        {
            if (y < h * 0.35) return true;
            if (y > h * 0.65) return false;
            return _insertBefore;
        }
        return y < h * 0.5;
    }

    private void MarkFoldRowFlags(System.Collections.Generic.IEnumerable<object> items)
    {
        VListFold fold = null;
        VListRow lastRow = null;
        int i = 0;
        int foldIndex = 0;
        foreach (object it in items)
        {
            VListFold nextFold = it as VListFold;
            if (nextFold != null)
            {
                if (fold != null)
                    fold.IsLastFold = false;
                CloseFoldFlags(fold, lastRow);
                nextFold.IsFirstFold = (fold == null);
                nextFold.IsLastFold = true;
                nextFold.IsAltFold = (foldIndex % 2) == 1;
                foldIndex++;
                fold = nextFold;
                lastRow = null;
                i = 0;
                continue;
            }
            VListRow row = it as VListRow;
            if (row != null)
            {
                row.IsAltRow = (i % 2) == 0;
                row.IsAltFold = fold != null && fold.IsAltFold;
                row.FoldForbid = fold != null && fold.FoldForbid;
                row.IsLastInFold = false;
                row.IsLastModule = false;
                lastRow = row;
                i++;
                continue;
            }
            CloseFoldFlags(fold, lastRow);
            fold = null;
            lastRow = null;
            i = 0;
        }
        CloseFoldFlags(fold, lastRow);
    }

    private static void CloseFoldFlags(VListFold fold, VListRow lastRow)
    {
        if (fold != null)
        {
            fold.HasBody = lastRow != null;
            // 模块下面没有可见行（折叠或无条目）时，模块头本身就是这一组的最后一行
            fold.IsLastInFold = lastRow == null;
            foreach (VListRow r in fold.ChildRows)
                r.FoldForbid = fold.FoldForbid;
        }
        if (lastRow != null)
        {
            lastRow.IsLastInFold = true;
            lastRow.IsLastModule = fold != null && fold.IsLastFold;
        }
    }

    private void EnsureDragUi()
    {
        if (_ghostPopup != null) return;
        _ghostText = new TextBlock
        {
            FontSize = 12,
            Padding = new Thickness(10, 5, 10, 5),
            MaxWidth = 280,
            TextTrimming = TextTrimming.CharacterEllipsis
        };
        _ghostText.SetResourceReference(TextBlock.ForegroundProperty, "TextMain");
        Border ghostBd = new Border
        {
            CornerRadius = new CornerRadius(3),
            BorderThickness = new Thickness(1),
            Child = _ghostText,
            Opacity = 0.94
        };
        ghostBd.SetResourceReference(Border.BackgroundProperty, "ControlBg");
        ghostBd.SetResourceReference(Border.BorderBrushProperty, "Accent");
        _ghostPopup = new Popup
        {
            AllowsTransparency = true,
            IsHitTestVisible = false,
            Placement = PlacementMode.Absolute,
            Child = ghostBd
        };
        _insertBar = new Border
        {
            Height = 4,
            MinWidth = 160,
            CornerRadius = new CornerRadius(2),
            IsHitTestVisible = false
        };
        _insertBar.SetResourceReference(Border.BackgroundProperty, "Accent");
        _insertPopup = new Popup
        {
            AllowsTransparency = true,
            IsHitTestVisible = false,
            Placement = PlacementMode.Absolute,
            Child = _insertBar
        };
    }

    private static string GhostLabel(VLItem vi)
    {
        VListRow row = vi as VListRow;
        if (row != null)
        {
            string tk = string.IsNullOrEmpty(row.TKStr) ? "" : "  " + row.TKStr;
            return (row.SeqNo ?? "") + " " + (row.Remark ?? "") + tk;
        }
        VListFold fold = vi as VListFold;
        if (fold != null)
            return fold.FoldRemark ?? "";
        return "";
    }

    private void ShowInsertMarker(ListBoxItem target, bool before)
    {
        EnsureDragUi();
        if (ReferenceEquals(_insertTarget, target) && _insertBefore == before && _insertPopup.IsOpen)
            return;
        _insertTarget = target;
        _insertBefore = before;
        Point screen = target.PointToScreen(new Point(0, before ? -2 : target.ActualHeight - 2));
        Point dip = DeviceToDip(target, screen);
        _insertBar.Width = Math.Max(160, target.ActualWidth);
        _insertPopup.HorizontalOffset = dip.X;
        _insertPopup.VerticalOffset = dip.Y;
        _insertPopup.IsOpen = true;
    }

    private void HideInsertMarker()
    {
        _insertTarget = null;
        if (_insertPopup != null)
            _insertPopup.IsOpen = false;
    }

    private void HideDragUi()
    {
        HideInsertMarker();
        if (_ghostPopup != null)
            _ghostPopup.IsOpen = false;
    }

    private static Point CursorDip(Visual v)
    {
        POINT pt;
        GetCursorPos(out pt);
        return DeviceToDip(v, new Point(pt.X, pt.Y));
    }

    private static Point DeviceToDip(Visual v, Point device)
    {
        PresentationSource src = PresentationSource.FromVisual(v);
        if (src != null && src.CompositionTarget != null)
            return src.CompositionTarget.TransformFromDevice.Transform(device);
        return device;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct POINT { public int X; public int Y; }
    [DllImport("user32.dll")]
    private static extern bool GetCursorPos(out POINT lpPoint);

    // ---- 解析工具 ----

    private VListRow ParseRow(string[] f)
    {
        VListRow r = new VListRow();
        r.Id = f[0];
        r.Remark = f.Length > 1 ? f[1] : "";
        r.TKStr = f.Length > 2 ? f[2] : "";
        r.TKType = f.Length > 3 ? ParseInt(f[3]) : 0;
        r.LoopText = f.Length > 4 ? f[4] : "";
        r.Forbid = f.Length > 5 && f[5] == "1";
        r.ColorHex = f.Length > 6 ? f[6] : "";
        r.SeqNo = f.Length > 7 ? f[7] : "";
        r.EditKind = f.Length > 8 ? f[8] : "0";
        // 扩展位：网络、菜单/UI、语音和定时宏不显示触发类型；字串宏保留可选触发类型。
        ApplyRowConfigFlags(r, f);
        FillSelMark(r);
        return r;
    }

    private void ApplyRowConfigFlags(VListRow r, string[] f)
    {
        r.Source = f.Length > 26 ? ParseInt(f[26]) : -1;
        // 行种类码（0=触发 1=轮盘 2=浮窗 3=替换）：合并后同一张表里可混排，
        // 行级语义一律以它为准，不再由页签 Symbol 决定。
        r.Kind = f.Length > 27 ? ParseInt(f[27]) : 0;
        // “宏”来源只取消外部绑定，来源选择仍须保留；单行刷新也同步布局。
        if (f.Length > 27) r.TKBtnEnabled = true;
        string[] glyphs = { "\uE92E", "\uE7FC", "\uE8D2", "\uE962", "\uEFA5", "\uE720", "\uE787", "\uE774", "\uE768" };
        r.SourceGlyph = r.Source >= 0 && r.Source < glyphs.Length ? glyphs[r.Source] : "\uE92E";
        r.MouseEntryVis = r.Source == 3 ? "Visible" : "Collapsed";
        r.TouchEntryVis = r.Source == 4 ? "Visible" : "Collapsed";
        r.TKTypeEnabled = r.Source <= 1;
        r.LoopEnabled = r.Kind == 1 || r.Kind == 2 || !(r.Source <= 1 && r.TKType == 2);
        // 按键替换只保留触发键，编辑按钮打开替换映射，循环次数禁用
        if (r.Kind == 3) {
            r.TKTypeEnabled = false;
            r.LoopEnabled = false;
        }
        bool isNetRow = f.Length > 9 && f[9] == "1";
        bool isImageConfigRow = r.Kind == 1 || r.Kind == 2 || (f.Length > 10 && f[10] == "1");
        bool isTimingRow = !isImageConfigRow && f.Length > 13 && f[13] == "1";
        bool isVoiceRow = f.Length > 15 && f[15] == "1";
        r.NetHelpVis = !isImageConfigRow && isNetRow ? "Visible" : "Collapsed";
        bool gestureEditor = r.Kind == 0 && r.TKType == -1;
        r.GestureEditorVis = gestureEditor ? "Visible" : "Collapsed";
        r.ConfigEditorVis = !gestureEditor && (r.Kind != 0 || r.Source != 8) ? "Visible" : "Collapsed";
        r.NetTypeVis = (r.Kind == 3 || r.Source == 2 || r.Source == 8 || isNetRow || isImageConfigRow || isTimingRow || isVoiceRow) ? "Collapsed" : "Visible";
        r.KeyInputVis = (isImageConfigRow || isTimingRow) ? "Collapsed" : "Visible";
        r.ImageConfigVis = isImageConfigRow ? "Visible" : "Collapsed";
        r.HasConfigImage = f.Length > 11 && f[11] == "1";
        r.ConfigImagePath = f.Length > 12 ? f[12] : "";
        r.TimingConfigVis = isTimingRow ? "Visible" : "Collapsed";
        r.HasTimingConfig = f.Length > 14 && f[14] == "1";
        // 按钮内部各图标的可见性：由数据侧直接给出 Visibility 字符串。
        // 模板里原本靠内联 Style + DataTrigger 切换，实测在注入的 DataTemplate 中不生效，
        // 导致键盘字形与键名同时可见并重叠；改成直接绑定后互斥关系由数据保证。
        bool isKeyInputRow = !isImageConfigRow && !isTimingRow;
        r.TKTextVis = isKeyInputRow && !string.IsNullOrEmpty(r.TKStr) ? "Visible" : "Collapsed";
        r.LegacyEntriesVis = (r.Source < 0 || r.Kind == 3) && isKeyInputRow && string.IsNullOrEmpty(r.TKStr) ? "Visible" : "Collapsed";
        r.TKGlyphVis = r.Source >= 0 && r.Kind != 3 && isKeyInputRow && string.IsNullOrEmpty(r.TKStr) ? "Visible" : "Collapsed";
        r.PhotoVis = (isImageConfigRow && !r.HasConfigImage) ? "Visible" : "Collapsed";
        r.TKThumbVis = (isImageConfigRow && r.HasConfigImage) ? "Visible" : "Collapsed";
        r.ClockVis = (isTimingRow && !r.HasTimingConfig) ? "Visible" : "Collapsed";
        r.TimerVis = (isTimingRow && r.HasTimingConfig) ? "Visible" : "Collapsed";
        r.EditPreview = new VListEditPreview(f, _requestIcon);
        r.Gesture = r.TKType == -1 && f.Length > 20 ? new VListGestureDisplay(f) : null;
    }

    private static void FillSelMark(VListRow r)
    {
        r.SelMark = ((char)0xE72A).ToString();
        r.SelMarkNo = "";
        r.SelMarkTip = "";
    }

    private static int ParseInt(string s)
    {
        int v;
        return int.TryParse(s, out v) ? v : 0;
    }

}

// 数据模板选择：按 item 类型选 RmtMacroRow / RmtFoldHeader（模板由 AHK 注入 Window.Resources）
public class VLTemplateSelector : System.Windows.Controls.DataTemplateSelector
{
    private System.Windows.Window _win;
    public VLTemplateSelector(System.Windows.Window win) { _win = win; }
    public override System.Windows.DataTemplate SelectTemplate(object item, DependencyObject container)
    {
        if (item is VListFold)
        {
            object r = _win.FindResource("RmtFoldHeader");
            if (r is System.Windows.DataTemplate) return (System.Windows.DataTemplate)r;
        }
        else if (item is VListAddFold)
        {
            object r = _win.FindResource("RmtAddFold");
            if (r is System.Windows.DataTemplate) return (System.Windows.DataTemplate)r;
        }
        else if (item is VListRow)
        {
            object r = _win.FindResource("RmtMacroRow");
            if (r is System.Windows.DataTemplate) return (System.Windows.DataTemplate)r;
        }
        return null;
    }
}

public abstract class VLItem : System.ComponentModel.INotifyPropertyChanged
{
    public event System.ComponentModel.PropertyChangedEventHandler PropertyChanged;
    public string Id;
    protected void Set<T>(ref T field, T value, string name)
    {
        field = value;
        if (PropertyChanged != null)
            PropertyChanged(this, new System.ComponentModel.PropertyChangedEventArgs(name));
    }
}

public class VListAddFold : VLItem { }

public class VListEditIcon
{
    public ImageSource Bitmap { get; internal set; }
    public string ImageVis { get { return Bitmap == null ? "Collapsed" : "Visible"; } }
    public string FallbackVis { get { return Bitmap == null ? "Visible" : "Collapsed"; } }
}

public class VListEditPreview : System.ComponentModel.INotifyPropertyChanged
{
    private readonly string[] _paths;
    private Action<string, Action<ImageSource>> _request;
    private VListEditIcon[] _icons;
    public event System.ComponentModel.PropertyChangedEventHandler PropertyChanged;
    public string EmptyVis { get { return _icons == null ? "Visible" : "Collapsed"; } }
    public string IconsVis { get { return _icons == null ? "Collapsed" : "Visible"; } }

    public VListEditPreview(string[] fields, Action<string, Action<ImageSource>> request)
    {
        // f[21..25] 为前五条指令图标。折叠及屏外行只保存路径，等绑定读取时再请求。
        _paths = fields.Skip(21).Take(5).Where(path => !string.IsNullOrEmpty(path)).ToArray();
        if (_paths.Length > 0) _request = request;
    }

    public VListEditIcon[] Icons
    {
        get
        {
            var request = _request;
            if (request == null) return _icons;
            _request = null;
            var icons = new VListEditIcon[_paths.Length];
            int remaining = icons.Length;
            // 解码期间保留“编辑宏”入口。同一行只刷新一次，回调不持有可回收的控件。
            for (int i = 0; i < icons.Length; i++)
            {
                var icon = icons[i] = new VListEditIcon();
                Action<ImageSource> ready = source =>
                {
                    icon.Bitmap = source;
                    if (--remaining != 0) return;
                    _icons = icons;
                    var changed = PropertyChanged;
                    if (changed == null) return;
                    foreach (string name in new[] { "Icons", "EmptyVis", "IconsVis" })
                        changed(this, new System.ComponentModel.PropertyChangedEventArgs(name));
                };
                if (_paths[i] == "-") ready(null);
                else request(_paths[i], ready);
            }
            return _icons;
        }
    }
}

public class VListRow : VLItem
{
    public VListEditPreview EditPreview { get { return _EditPreview; } set { Set(ref _EditPreview, value, "EditPreview"); } } private VListEditPreview _EditPreview;
    public string Remark { get { return _Remark; } set { Set(ref _Remark, value, "Remark"); } } private string _Remark;
    public string TKStr { get { return _TKStr; } set { Set(ref _TKStr, value, "TKStr"); } } private string _TKStr;
    public int Source { get { return _Source; } set { Set(ref _Source, value, "Source"); UpdateSourceVisibility(); } } private int _Source = -1;
    public string SourceVis { get { return _SourceVis; } } private string _SourceVis = "Collapsed";
    // 行种类码：0=触发 1=轮盘 2=浮窗 3=替换
    public int Kind { get { return _Kind; } set { Set(ref _Kind, value, "Kind"); UpdateSourceVisibility(); } } private int _Kind;
    private void UpdateSourceVisibility() { Set(ref _SourceVis, Source >= 0 && Kind == 0 ? "Visible" : "Collapsed", "SourceVis"); }
    public string LegacyEntriesVis { get { return _LegacyEntriesVis; } set { Set(ref _LegacyEntriesVis, value, "LegacyEntriesVis"); } } private string _LegacyEntriesVis;
    public string SourceGlyph { get { return _SourceGlyph; } set { Set(ref _SourceGlyph, value, "SourceGlyph"); } } private string _SourceGlyph;
    public string MouseEntryVis { get { return _MouseEntryVis; } set { Set(ref _MouseEntryVis, value, "MouseEntryVis"); } } private string _MouseEntryVis;
    public string TouchEntryVis { get { return _TouchEntryVis; } set { Set(ref _TouchEntryVis, value, "TouchEntryVis"); } } private string _TouchEntryVis;
    public int TKType { get { return _TKType; } set { Set(ref _TKType, value, "TKType"); } } private int _TKType;
    public string LoopText { get { return _LoopText; } set { Set(ref _LoopText, value, "LoopText"); } } private string _LoopText;
    public bool Forbid { get { return _Forbid; } set { Set(ref _Forbid, value, "Forbid"); } } private bool _Forbid;
    public string ColorHex { get { return _ColorHex; } set { Set(ref _ColorHex, value, "ColorHex"); } } private string _ColorHex;
    public string SeqNo { get { return _SeqNo; } set { Set(ref _SeqNo, value, "SeqNo"); } } private string _SeqNo;
    public bool TKBtnEnabled { get { return _TKBtnEnabled; } set { Set(ref _TKBtnEnabled, value, "TKBtnEnabled"); } } private bool _TKBtnEnabled;
    public bool TKTypeEnabled { get { return _TKTypeEnabled; } set { Set(ref _TKTypeEnabled, value, "TKTypeEnabled"); } } private bool _TKTypeEnabled;
    public bool LoopEnabled { get { return _LoopEnabled; } set { Set(ref _LoopEnabled, value, "LoopEnabled"); } } private bool _LoopEnabled;
    public bool IsAltRow { get { return _IsAltRow; } set { Set(ref _IsAltRow, value, "IsAltRow"); } } private bool _IsAltRow;
    public bool IsAltFold { get { return _IsAltFold; } set { Set(ref _IsAltFold, value, "IsAltFold"); } } private bool _IsAltFold;
    public bool IsLastInFold { get { return _IsLastInFold; } set { Set(ref _IsLastInFold, value, "IsLastInFold"); } } private bool _IsLastInFold;
    public bool IsLastModule { get { return _IsLastModule; } set { Set(ref _IsLastModule, value, "IsLastModule"); } } private bool _IsLastModule;
    public string EditKind { get { return _EditKind; } set { Set(ref _EditKind, value, "EditKind"); } } private string _EditKind;
    public bool FoldForbid { get { return _FoldForbid; } set { Set(ref _FoldForbid, value, "FoldForbid"); } } private bool _FoldForbid;
    public bool RowSel { get { return _RowSel; } set { Set(ref _RowSel, value, "RowSel"); } } private bool _RowSel;
    public string SelMark { get { return _SelMark; } set { Set(ref _SelMark, value, "SelMark"); } } private string _SelMark;
    public string SelMarkNo { get { return _SelMarkNo; } set { Set(ref _SelMarkNo, value, "SelMarkNo"); } } private string _SelMarkNo;
    public string SelMarkTip { get { return _SelMarkTip; } set { Set(ref _SelMarkTip, value, "SelMarkTip"); } } private string _SelMarkTip;
    // 网络宏/图片配置宏的专属可见性。
    public string NetHelpVis { get { return _NetHelpVis; } set { Set(ref _NetHelpVis, value, "NetHelpVis"); } } private string _NetHelpVis;
    public string NetTypeVis { get { return _NetTypeVis; } set { Set(ref _NetTypeVis, value, "NetTypeVis"); } } private string _NetTypeVis;
    public string ConfigEditorVis { get { return _ConfigEditorVis; } set { Set(ref _ConfigEditorVis, value, "ConfigEditorVis"); } } private string _ConfigEditorVis;
    public string GestureEditorVis { get { return _GestureEditorVis; } set { Set(ref _GestureEditorVis, value, "GestureEditorVis"); } } private string _GestureEditorVis;
    public string KeyInputVis { get { return _KeyInputVis; } set { Set(ref _KeyInputVis, value, "KeyInputVis"); } } private string _KeyInputVis;
    public string ImageConfigVis { get { return _ImageConfigVis; } set { Set(ref _ImageConfigVis, value, "ImageConfigVis"); } } private string _ImageConfigVis;
    public bool HasConfigImage { get { return _HasConfigImage; } set { Set(ref _HasConfigImage, value, "HasConfigImage"); } } private bool _HasConfigImage;
    public string ConfigImagePath { get { return _ConfigImagePath; } set { Set(ref _ConfigImagePath, value, "ConfigImagePath"); } } private string _ConfigImagePath;
    public string TimingConfigVis { get { return _TimingConfigVis; } set { Set(ref _TimingConfigVis, value, "TimingConfigVis"); } } private string _TimingConfigVis;
    public bool HasTimingConfig { get { return _HasTimingConfig; } set { Set(ref _HasTimingConfig, value, "HasTimingConfig"); } } private bool _HasTimingConfig;
    // 触发键按钮内部：文本 / 键盘字形 / 图片缩略图 / 时钟 / 秒表 的可见性（直接绑 Visibility）。
    public string TKTextVis { get { return _TKTextVis; } set { Set(ref _TKTextVis, value, "TKTextVis"); } } private string _TKTextVis;
    public string TKGlyphVis { get { return _TKGlyphVis; } set { Set(ref _TKGlyphVis, value, "TKGlyphVis"); } } private string _TKGlyphVis;
    public string PhotoVis { get { return _PhotoVis; } set { Set(ref _PhotoVis, value, "PhotoVis"); } } private string _PhotoVis;
    public string TKThumbVis { get { return _TKThumbVis; } set { Set(ref _TKThumbVis, value, "TKThumbVis"); } } private string _TKThumbVis;
    public string ClockVis { get { return _ClockVis; } set { Set(ref _ClockVis, value, "ClockVis"); } } private string _ClockVis;
    public string TimerVis { get { return _TimerVis; } set { Set(ref _TimerVis, value, "TimerVis"); } } private string _TimerVis;
    public VListGestureDisplay Gesture { get { return _gesture; } set { Set(ref _gesture, value, "Gesture"); } }
    private VListGestureDisplay _gesture;
}

public class VListGestureDisplay
{
    public VListGestureDisplay(string[] fields)
    {
        MouseStart = fields[16];
        MousePath = fields[17];
        TouchText = fields[18];
        MouseVis = fields[19];
        TouchVis = fields[20];
    }

    public string MouseStart { get; private set; }
    public string MousePath { get; private set; }
    public string TouchText { get; private set; }
    public string MouseVis { get; private set; }
    public string TouchVis { get; private set; }
    public string MouseIconVis { get { return MouseStart == "M0,0" ? "Visible" : "Collapsed"; } }
    public string TouchIconVis { get { return string.IsNullOrEmpty(TouchText) ? "Visible" : "Collapsed"; } }
}

public class VListFold : VLItem
{
    public int FoldSource
    {
        get { return _FoldSource; }
        set
        {
            Set(ref _FoldSource, value, "FoldSource");
            Set(ref _FoldKeyVis, value < 2 ? "Visible" : "Collapsed", "FoldKeyVis");
            Set(ref _FoldTriggerGlyph, char.ConvertFromUtf32(new int[] { 0xE92E, 0xE7FC, 0xE8D2, 0xE962, 0xEFA5, 0xE720 }[Math.Max(0, Math.Min(5, value))]), "FoldTriggerGlyph");
        }
    }
    private int _FoldSource;
    // 模块种类码：0=触发 1=轮盘 2=浮窗 3=替换；空模块可切换。
    public bool FoldKindEnabled { get { return _FoldKindEnabled; } set { Set(ref _FoldKindEnabled, value, "FoldKindEnabled"); } } private bool _FoldKindEnabled;
    public int FoldKind { get { return _FoldKind; } set { Set(ref _FoldKind, value, "FoldKind"); } } private int _FoldKind;
    public string FoldKindLabel { get { return _FoldKindLabel; } set { Set(ref _FoldKindLabel, value, "FoldKindLabel"); } } private string _FoldKindLabel = "";
    public string FoldKindGlyph { get { return _FoldKindGlyph; } set { Set(ref _FoldKindGlyph, value, "FoldKindGlyph"); } } private string _FoldKindGlyph = "\uE8C9";
    public string FoldKeyVis { get { return _FoldKeyVis; } } private string _FoldKeyVis = "Visible";
    public string FoldTriggerGlyph { get { return _FoldTriggerGlyph; } } private string _FoldTriggerGlyph = "\uE92E";
    public string FoldTriggerText { get { return _FoldTriggerText; } set { Set(ref _FoldTriggerText, value, "FoldTriggerText"); } }
    private string _FoldTriggerText;
    public string FoldRemark { get { return _FoldRemark; } set { Set(ref _FoldRemark, value, "FoldRemark"); } } private string _FoldRemark;
    public string FoldFront { get { return _FoldFront; } set { Set(ref _FoldFront, value, "FoldFront"); } } private string _FoldFront;
    public bool FoldForbid { get { return _FoldForbid; } set { Set(ref _FoldForbid, value, "FoldForbid"); } } private bool _FoldForbid;
    public int FoldTKType { get { return _FoldTKType; } set { Set(ref _FoldTKType, value, "FoldTKType"); } } private int _FoldTKType;
    public string FoldTK { get { return _FoldTK; } set { Set(ref _FoldTK, value, "FoldTK"); } } private string _FoldTK;
    public string FoldTKStr
    {
        get { return _FoldTKStr; }
        set
        {
            Set(ref _FoldTKStr, value, "FoldTKStr");
            // 折叠头触发键按钮复用 RmtMacroRow 的内部模板，同样绑 TKTextVis / TKGlyphVis
            TKTextVis = string.IsNullOrEmpty(value) ? "Collapsed" : "Visible";
            TKGlyphVis = string.IsNullOrEmpty(value) ? "Visible" : "Collapsed";
        }
    } private string _FoldTKStr;
    public string TKTextVis { get { return _TKTextVis; } set { Set(ref _TKTextVis, value, "TKTextVis"); } } private string _TKTextVis;
    public string TKGlyphVis { get { return _TKGlyphVis; } set { Set(ref _TKGlyphVis, value, "TKGlyphVis"); } } private string _TKGlyphVis;
    public bool Folded { get { return _Folded; } set { Set(ref _Folded, value, "Folded"); } } private bool _Folded;
    public bool HasBody { get { return _HasBody; } set { Set(ref _HasBody, value, "HasBody"); } } private bool _HasBody;
    // 这一组（模块）的最后一行：折叠或无条目时模块头自己是最后一行，用来收卡片圆角与下边线
    public bool IsLastInFold { get { return _IsLastInFoldFold; } set { Set(ref _IsLastInFoldFold, value, "IsLastInFold"); } } private bool _IsLastInFoldFold;
    public bool IsFirstFold { get { return _IsFirstFold; } set { Set(ref _IsFirstFold, value, "IsFirstFold"); } } private bool _IsFirstFold;
    public bool IsLastFold { get { return _IsLastFold; } set { Set(ref _IsLastFold, value, "IsLastFold"); } } private bool _IsLastFold;
    public bool IsAltFold { get { return _IsAltFold; } set { Set(ref _IsAltFold, value, "IsAltFold"); } } private bool _IsAltFold;
    public bool ShowTKRow { get; set; }
    public bool ShowFront { get; set; }
    public bool FoldTKTypeEnabled { get; set; }
    public string ShowTKRowVisibility { get { return ShowTKRow ? "Visible" : "Collapsed"; } }
    public string ShowFrontVisibility { get { return ShowFront ? "Visible" : "Collapsed"; } }
    public System.Collections.Generic.List<VListRow> ChildRows = new System.Collections.Generic.List<VListRow>();
}


