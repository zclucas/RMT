// =============================================================================
// IPC command dispatch: WndProc/ProcessMessage/ProcessSingleMessage
// =============================================================================
using System;
using System.Linq;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Automation.Peers;
using System.Windows.Automation.Provider;
using RowProviders = System.Collections.Generic.List<System.Windows.Automation.Provider.IRawElementProviderSimple>;
using System.Windows.Controls.Primitives;
using System.Windows.Interop;
using System.Runtime.InteropServices;
using System.Text;
using System.Xml;
using System.Reflection;
using System.Windows.Documents;
using System.Windows.Media;
using System.Windows.Markup;
using CardBorder = System.Windows.Controls.Border;
using Color = System.Windows.Media.Color;

#if ENABLE_AVALONEDIT
using ICSharpCode.AvalonEdit;
using ICSharpCode.AvalonEdit.Highlighting;
using ICSharpCode.AvalonEdit.CodeCompletion;
using ICSharpCode.AvalonEdit.Document;
using ICSharpCode.AvalonEdit.Editing;
using ICSharpCode.AvalonEdit.Folding;
using ICSharpCode.AvalonEdit.Rendering;
using ICSharpCode.AvalonEdit.Search;
#endif
#if ENABLE_DOCUMENT
using DocumentFormat.OpenXml;
using DocumentFormat.OpenXml.Packaging;
#endif
public partial class AhkWpfEngine
{
    // Cache one alpha-blended CUR with a central hotspot and a contrasting outline.
    private System.Windows.Input.Cursor rotateCursor;
    private System.Windows.Input.Cursor GetRotateCursor()
    {
        if (rotateCursor != null) return rotateCursor;
        var glyph = FindControlByPath("ImageRotateGlyph") as System.Windows.Shapes.Path;
        if (glyph == null || glyph.Data == null) return System.Windows.Input.Cursors.Hand;
        var visual = new DrawingVisual();
        using (var dc = visual.RenderOpen())
        {
            dc.PushTransform(new ScaleTransform(1.6, 1.6));
            dc.DrawGeometry(Brushes.White, new Pen(Brushes.White, 1.8), glyph.Data);
            dc.DrawGeometry(Brushes.Black, null, glyph.Data);
            dc.Pop();
        }
        var bitmap = new System.Windows.Media.Imaging.RenderTargetBitmap(32, 32, 96, 96, PixelFormats.Pbgra32);
        bitmap.Render(visual);
        var png = new System.Windows.Media.Imaging.PngBitmapEncoder();
        png.Frames.Add(System.Windows.Media.Imaging.BitmapFrame.Create(bitmap));
        using (var stream = new System.IO.MemoryStream())
        using (var writer = new System.IO.BinaryWriter(stream))
        {
            stream.Position = 22;
            png.Save(stream);
            stream.Position = 0;
            writer.Write(new byte[] { 0,0, 2,0, 1,0, 32,32, 0,0, 16,0, 16,0 });
            writer.Write((int)stream.Length - 22);
            writer.Write(22);
            stream.Position = 0;
            rotateCursor = new System.Windows.Input.Cursor(stream, true);
            return rotateCursor;
        }
    }

    // 三个区域共享窗口级图标缓存。后台只读本地文件、解码并冻结位图，控件只在 UI 线程更新。
    readonly System.Collections.Generic.Dictionary<string, ImageSource> macroIcons =
        new System.Collections.Generic.Dictionary<string, ImageSource>(StringComparer.OrdinalIgnoreCase);
    readonly System.Collections.Generic.Dictionary<string, System.Collections.Generic.List<Action<ImageSource>>> iconWaiters =
        new System.Collections.Generic.Dictionary<string, System.Collections.Generic.List<Action<ImageSource>>>(StringComparer.OrdinalIgnoreCase);

    void RequestTimelineIcon(string key, Action<ImageSource> apply)
    {
        string path;
        if (rowIcons.TryGetValue(key, out path)) RequestIconSource(path, apply);
    }

    void RequestMacroIcon(Image icon, string path)
    {
        RequestIconSource(path, source => icon.Source = source);
    }

    void RequestIconSource(string path, Action<ImageSource> apply)
    {
        if (string.IsNullOrEmpty(path)) return;
        ImageSource source;
        if (macroIcons.TryGetValue(path, out source)) { apply(source); return; }
        System.Collections.Generic.List<Action<ImageSource>> targets;
        if (iconWaiters.TryGetValue(path, out targets)) { targets.Add(apply); return; }
        iconWaiters[path] = new System.Collections.Generic.List<Action<ImageSource>> { apply };
        var dispatcher = win.Dispatcher;
        System.Threading.ThreadPool.QueueUserWorkItem(_ =>
        {
            ImageSource decoded = null;
            try
            {
                var uri = new Uri(path, UriKind.Absolute);
                if (uri.IsFile)
                {
                    var bitmap = new System.Windows.Media.Imaging.BitmapImage();
                    bitmap.BeginInit();
                    bitmap.CacheOption = System.Windows.Media.Imaging.BitmapCacheOption.OnLoad;
                    bitmap.UriSource = uri;
                    bitmap.EndInit();
                    bitmap.Freeze();
                    decoded = bitmap;
                }
            }
            catch (Exception) { /* 缺图仍保留固定图标位和可操作的文字。 */ }
            if (dispatcher.HasShutdownStarted) return;
            dispatcher.BeginInvoke(System.Windows.Threading.DispatcherPriority.Background, new Action(() =>
            {
                System.Collections.Generic.List<Action<ImageSource>> waiting;
                if (!iconWaiters.TryGetValue(path, out waiting)) return;
                iconWaiters.Remove(path);
                macroIcons[path] = decoded;
                foreach (var target in waiting) target(decoded);
            }));
        });
    }

    private Image MacroIcon(string path, double size, double gap)
    {
        var icon = new Image { Width = size, Height = size, Margin = new Thickness(0, 0, gap, 0),
            VerticalAlignment = VerticalAlignment.Center };
        RequestMacroIcon(icon, path);
        return icon;
    }

    // 分类折叠时不创建按钮模板。实际显示或重新套用模板时才请求图标。
    void LoadPaletteIcon(Button button)
    {
        if (!button.IsVisible || button.Template == null) return;
        var image = button.Template.FindName("RmtCmdIcon", button) as Image;
        if (image != null && image.Source == null) RequestMacroIcon(image, button.Tag as string);
    }

    void BindPaletteIcons()
    {
        var panel = win.FindName("RmtCommandPalette") as StackPanel;
        if (panel == null) return;
        WalkLogicalTree(panel, node =>
        {
            var button = node as Button;
            if (button == null || !(button.Name.StartsWith("CmdBtn_", StringComparison.Ordinal)
                || button.Name.StartsWith("CmdBtnFav_", StringComparison.Ordinal))) return;
            button.Loaded += (s, e) => LoadPaletteIcon(button);
            button.IsVisibleChanged += (s, e) =>
            {
                if (button.IsLoaded && button.IsVisible)
                    button.Dispatcher.BeginInvoke(System.Windows.Threading.DispatcherPriority.Background,
                        new Action(() => LoadPaletteIcon(button)));
            };
        });
    }

    // 首次右键时才创建对应分类，点击仅回传操作和指令序号，不抓取整窗状态。
    private void SetMacroCommands(MenuItem parent, string data)
    {
        var rows = data.Split('\n');
        string action = rows[0];
        if (action != "Next" && action != "Root" && action != "Add") return;
        parent.Items.Clear();
        MenuItem group = null;
        for (int i = 1; i < rows.Length; i++)
        {
            var fields = rows[i].Split(new[] { '|' }, 4);
            if (fields.Length != 4) continue;
            if (fields[1].Length == 0)
                group = null;
            else if (group == null || !Equals(group.Header, fields[1]))
            {
                group = new MenuItem { Header = fields[1] };
                parent.Items.Add(group);
            }
            var item = new MenuItem { Header = fields[3], IsEnabled = fields[0] != "0" };
            if (fields[2].Length != 0) item.Tag = fields[2];
            if (item.IsEnabled)
            {
                string command = action + "_" + fields[0];
                item.Click += (sender, e) => SendToAhkAsync("EVENT|" + winId + "|Window|MacroCommand|"
                    + BridgeUtil.LengthPrefix(command) + "\n");
            }
            (group ?? parent).Items.Add(item);
        }
    }

    // 列表重建后，旧行的 UI Automation 代理可能通过父级继续引用整个编辑器。
    // 只取将要移除的行。保留列表本身和未变化的行，供辅助功能继续使用。
    private sealed class MacroRowProviders : ListBoxAutomationPeer
    {
        [DllImport("UIAutomationCore.dll")]
        private static extern int UiaDisconnectProvider([MarshalAs(UnmanagedType.Interface)] IRawElementProviderSimple provider);

        private static bool unsupported;
        private MacroRowProviders(ListBox list) : base(list) { }

        public static RowProviders Capture(ItemsControl control, object item = null)
        {
            var list = control as ListBox;
            if (unsupported || list == null || (list.Name != "MacroTree" && list.Name != "MinimapList")) return null;
            try
            {
                var parent = UIElementAutomationPeer.FromElement(list);
                if (parent == null) return null;
                var reader = new MacroRowProviders(list);
                var providers = new RowProviders();
                if (item == null)
                {
                    var children = parent.GetChildren();
                    if (children == null) return null;
                    foreach (var row in children)
                        if (row is ListBoxItemAutomationPeer) providers.Add(reader.ProviderFromPeer(row));
                }
                else
                {
                    var row = list.ItemContainerGenerator.ContainerFromItem(item) as UIElement;
                    var peer = row == null ? null : UIElementAutomationPeer.FromElement(row);
                    if (peer == null || !(peer.EventsSource is ListBoxItemAutomationPeer)) return null;
                    providers.Add(reader.ProviderFromPeer(peer.EventsSource));
                }
                return providers;
            }
            catch (InvalidOperationException) { return null; }
        }

        // 只在移除成功后投递。同步窗口消息返回前不能发起出站 COM 调用。
        public static void Retire(ItemsControl list, RowProviders providers)
        {
            if (providers != null && providers.Count != 0)
                list.Dispatcher.BeginInvoke(new Action(() => Disconnect(providers)));
        }

        private static void Disconnect(RowProviders providers)
        {
            if (unsupported) return;
            try
            {
                foreach (var provider in providers)
                    if (provider != null) UiaDisconnectProvider(provider);
            }
            catch (EntryPointNotFoundException) { unsupported = true; } // Windows 7
            catch (DllNotFoundException) { unsupported = true; }
            catch (COMException) { }
        }
    }

    private int _previewVersion;

    // 缩略图分批绘制，输入事件优先。刷新或关闭后不再追加上一版的行。
    private void SetMacroPreview(ListBox list, string data)
    {
        string[] rows = data.Split('\n');
        int selected;
        if (!int.TryParse(rows[0], out selected)) return;
        int version = ++_previewVersion;
        var retired = MacroRowProviders.Capture(list);
        list.Items.Clear();
        MacroRowProviders.Retire(list, retired);
        int next = 1;
        Action append = null;
        append = () =>
        {
            if (version != _previewVersion || !list.IsLoaded) return;
            var budget = System.Diagnostics.Stopwatch.StartNew();
            while (next < rows.Length)
            {
                AddMacroPreview(list, rows[next++]);
                if (budget.ElapsedMilliseconds >= 5) break;
            }
            if (next < rows.Length)
                list.Dispatcher.BeginInvoke(System.Windows.Threading.DispatcherPriority.Background, append);
            else if (selected >= 0 && selected < list.Items.Count && list.SelectedIndex < 0)
                list.SelectedIndex = selected;
        };
        list.Dispatcher.BeginInvoke(System.Windows.Threading.DispatcherPriority.Background, append);
    }

    // 缩略图只传递数据，保留 ListBoxItem 的选择、悬停和键盘行为。
    private void AddMacroPreview(ListBox list, string data)
    {
        var f = data.Split(new[] { '|' }, 9);
        if (f.Length != 9) return;
        int depth, size;
        double font;
        if (!int.TryParse(f[1], out depth) || !int.TryParse(f[2], out size)
            || !double.TryParse(f[3], System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture, out font)) return;
        string label = System.Net.WebUtility.HtmlDecode(f[7]);
        string tip = f[8].Length == 0 ? label : System.Net.WebUtility.HtmlDecode(f[8]);
        var text = new TextBlock {
            Text = label, FontFamily = new System.Windows.Media.FontFamily("Consolas, Microsoft YaHei"), FontSize = font,
            LayoutTransform = new ScaleTransform(0.25, 0.25), Opacity = 0.9,
            VerticalAlignment = VerticalAlignment.Center, TextTrimming = TextTrimming.CharacterEllipsis
        };
        if (f[4].StartsWith("#", StringComparison.Ordinal))
            text.Foreground = new SolidColorBrush((Color)ColorConverter.ConvertFromString(f[4]));
        else
            text.SetResourceReference(TextBlock.ForegroundProperty, "TextSub");
        var row = new DockPanel { MinHeight = size, Margin = new Thickness(depth * 6, 0, 0, 0) };
        var bar = new System.Windows.Controls.Border { Width = 2, Height = size, CornerRadius = new CornerRadius(1), VerticalAlignment = VerticalAlignment.Center };
        bar.SetBinding(System.Windows.Controls.Border.BackgroundProperty, new System.Windows.Data.Binding("Foreground") { Source = text });
        row.Children.Add(bar);
        if (f[5].Length > 0)
            row.Children.Add(MacroIcon(f[5], size, 2));
        row.Children.Add(text);
        FrameworkElement content = row;
        if (f[6].Length != 0)
        {
            // 每层区块保留一条色带，最内层另带半透明底色。
            var layers = new Grid();
            string[] bands = f[6].Split(',');
            for (int i = 0; i < bands.Length; i++)
            {
                int hash = bands[i].IndexOf('#'), level;
                if (hash <= 0 || !int.TryParse(bands[i].Substring(0, hash), out level)) continue;
                var color = (Color)ColorConverter.ConvertFromString(bands[i].Substring(hash));
                var band = new System.Windows.Controls.Border { BorderThickness = new Thickness(2, 0, 0, 0),
                    Margin = new Thickness(level * 6, 0, 0, 0), BorderBrush = new SolidColorBrush(color) };
                if (i == bands.Length - 1)
                {
                    color.A = 0x1A;
                    band.Background = new SolidColorBrush(color);
                    row.Margin = new Thickness(Math.Max(0, depth - level) * 6 + 1, 0, 0, 0);
                    band.Child = row;
                }
                layers.Children.Add(band);
            }
            content = layers;
        }
        var item = new ListBoxItem { Tag = f[0], ToolTip = tip, Content = content };
        list.Items.Add(item);
        ApplyUiMetricsTo(item);
    }

    // AddXamlItem 和 InsertXamlItem 都在注册子控件名之前补全指令行，包括嵌套的分栏。
    readonly System.Collections.Generic.Dictionary<string, string> rowIcons =
        new System.Collections.Generic.Dictionary<string, string>(StringComparer.Ordinal);
    System.Windows.Media.FontFamily rowFont;

    // 紧凑行只包含深度、展开状态、背景资源和指令数据。正文在最后，可包含任意竖线。
    void BuildMacroRow(System.Windows.Controls.Border border, string data)
    {
        string[] row = data.Split(new[] { '|' }, 6);
        int depth, state, flags;
        if (row.Length != 6 || !int.TryParse(row[3], out flags) || !int.TryParse(row[0], out depth) || depth < 0)
            throw new FormatException("Invalid macro row");
        // 深层行的状态后附各祖先列的续线标记。普通根行不增加字段或分配。
        int separator = row[1].IndexOf(':');
        string guides = separator < 0 ? "" : row[1].Substring(separator + 1);
        if (!int.TryParse(separator < 0 ? row[1] : row[1].Substring(0, separator), out state))
            throw new FormatException("Invalid macro row state");
        string id = border.Name.Substring("CardBd_".Length);
        border.Tag = id;
        border.SetResourceReference(CardBorder.BackgroundProperty, row[2]);
        string path;
        if (!rowIcons.TryGetValue(row[4], out path)) path = row[4];
        var reused = border.Child as StackPanel;
        if (reused != null)
        {
            // 普通行顺序由 MacroSlot 和 AppendCardContent 固定。覆盖所有随指令变化的属性。
            reused.Name = "CardInner_" + id;
            reused.Opacity = (state & 8) == 0 ? 1 : 0.42;
            var icon = (Image)reused.Children[1];
            icon.Source = null;
            RequestMacroIcon(icon, path);
            ResetMarker((Grid)reused.Children[2], "Dbg_" + id, (flags & 1) != 0);
            ResetMarker((Grid)reused.Children[3], "Cur_" + id, (flags & 2) != 0);
            ResetMarker((Grid)reused.Children[4], "Brk_" + id, (flags & 4) != 0);
            var text = (TextBlock)reused.Children[5];
            text.Name = "Txt_" + id;
            text.Text = row[5];
            text.FontFamily = rowFont;
            return;
        }
        border.Padding = new Thickness(0, 0, 4, 0);
        var panel = new StackPanel { Name = "CardInner_" + id, Orientation = Orientation.Horizontal,
            MinHeight = 28, Opacity = (state & 8) == 0 ? 1 : 0.42 };
        border.Child = panel;
        if (depth > 0)
        {
            panel.Children.Add(MacroSlot());
            for (int i = 1; i < depth; i++)
            {
                bool continued = i <= guides.Length ? guides[i - 1] == '1' : (state & 16) == 0;
                panel.Children.Add(continued ? (UIElement)MacroGuide(false, false) : MacroSlot());
            }
        }
        if ((state & 3) != 0)
        {
            var label = new TextBlock { Name = "Arrow_" + id + "_Txt",
                Text = (state & 1) != 0 ? "\uE70D" : "\uE76C", FontSize = 11, FontWeight = FontWeights.Normal, Opacity = 0.55,
                FontFamily = new System.Windows.Media.FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets"),
                Margin = new Thickness(0, 0, depth > 0 ? 4 : 0, 0) };
            label.SetResourceReference(TextBlock.ForegroundProperty, "TextMain");
            var arrow = new Button { Name = "Arrow_" + id, Content = label, Width = 20,
                Margin = new Thickness(0), Padding = new Thickness(0), BorderThickness = new Thickness(0),
                Background = Brushes.Transparent, Cursor = System.Windows.Input.Cursors.Hand, Focusable = false,
                VerticalAlignment = VerticalAlignment.Stretch, Template = (ControlTemplate)win.Resources["RmtCardArrow"] };
            Panel.SetZIndex(arrow, 1);
            panel.Children.Add(arrow);
        }
        else if (depth == 0) panel.Children.Add(MacroSlot());
        else
        {
            var guide = MacroGuide(true, (state & 4) != 0);
            guide.Children.Add(new System.Windows.Controls.Border { Name = "Arrow_" + id, Width = 0, Height = 0,
                Child = new TextBlock { Name = "Arrow_" + id + "_Txt" } });
            panel.Children.Add(guide);
        }
        AppendCardContent(panel, id, flags, path, rowFont, row[5]);
    }

    static void ResetMarker(Grid marker, string name, bool visible)
    {
        marker.Name = name;
        marker.Visibility = visible ? Visibility.Visible : Visibility.Collapsed;
    }

    static System.Windows.Controls.Border MacroSlot()
    {
        return new System.Windows.Controls.Border { Width = 20, Height = 20, Background = Brushes.Transparent };
    }

    static Grid MacroGuide(bool elbow, bool last)
    {
        var grid = new Grid { Width = 20 };
        if (last)
        {
            grid.RowDefinitions.Add(new RowDefinition());
            grid.RowDefinitions.Add(new RowDefinition());
        }
        var vertical = new System.Windows.Shapes.Rectangle { Width = 1, HorizontalAlignment = HorizontalAlignment.Left,
            Margin = new Thickness(8, 0, 0, 0), SnapsToDevicePixels = true };
        vertical.SetResourceReference(System.Windows.Shapes.Shape.FillProperty, "ControlBorder");
        grid.Children.Add(vertical);
        if (elbow)
        {
            var horizontal = new System.Windows.Shapes.Rectangle { Height = 1, VerticalAlignment = VerticalAlignment.Center,
                Margin = new Thickness(8, 0, 0, 0), SnapsToDevicePixels = true };
            horizontal.SetResourceReference(System.Windows.Shapes.Shape.FillProperty, "ControlBorder");
            if (last) Grid.SetRowSpan(horizontal, 2);
            grid.Children.Add(horizontal);
        }
        return grid;
    }

    private void CompleteMacroCard(object element)
    {
        var border = element as System.Windows.Controls.Border;
        if (border != null && border.Name.StartsWith("CardBd_", StringComparison.Ordinal))
        {
            var data = border.Tag as string;
            if (data != null && data.StartsWith("RmtRow|", StringComparison.Ordinal))
                BuildMacroRow(border, data.Substring(7));
            return;
        }
        var panel = element as StackPanel;
        if (panel == null || !panel.Name.StartsWith("CardInner_", StringComparison.Ordinal)) return;
        var tag = panel.Tag as string;
        if (tag == null || !tag.StartsWith("RmtCard|", StringComparison.Ordinal)) return;
        var fields = tag.Split(new[] { '|' }, 5);
        int flags;
        if (fields.Length != 5 || !int.TryParse(fields[1], out flags)) return;
        panel.ClearValue(FrameworkElement.TagProperty);
        string id = panel.Name.Substring("CardInner_".Length);
        AppendCardContent(panel, id, flags, fields[2], new System.Windows.Media.FontFamily(fields[3]), fields[4]);
    }

    void AppendCardContent(StackPanel panel, string id, int flags, string path, System.Windows.Media.FontFamily font, string label)
    {
        panel.Children.Add(MacroIcon(path, 16, 4));
        AddMacroMarker(panel, "Dbg_" + id, 14, (flags & 1) != 0);
        AddMacroMarker(panel, "Cur_" + id, 10, (flags & 2) != 0);
        AddMacroMarker(panel, "Brk_" + id, 10, (flags & 4) != 0);
        var text = new TextBlock { Name = "Txt_" + id, Text = label,
            VerticalAlignment = VerticalAlignment.Center, FontFamily = font };
        text.SetResourceReference(TextBlock.ForegroundProperty, "TextMain");
        // 预取卡片尚未挂到视觉树。直接绑定编辑器列表，避免离屏行沿用默认字号。
        var tree = win.FindName("MacroTree") as ListBox;
        var size = new System.Windows.Data.Binding("FontSize");
        if (tree != null) size.Source = tree;
        else size.RelativeSource = new System.Windows.Data.RelativeSource(System.Windows.Data.RelativeSourceMode.FindAncestor, typeof(ListBox), 1);
        text.SetBinding(TextBlock.FontSizeProperty, size);
        panel.Children.Add(text);
    }

    // 保留增量更新所需的具名容器，第一次可见时才构建矢量图形。
    private static void AddMacroMarker(StackPanel panel, string name, double width, bool visible)
    {
        var marker = new Grid { Name = name, Width = width, Height = 12, Margin = new Thickness(0, 0, 4, 0),
            VerticalAlignment = VerticalAlignment.Center, Visibility = visible ? Visibility.Visible : Visibility.Collapsed };
        marker.IsVisibleChanged += ShowMacroMarker;
        panel.Children.Add(marker);
    }

    private static void ShowMacroMarker(object sender, DependencyPropertyChangedEventArgs args)
    {
        if (!(bool)args.NewValue) return;
        var marker = (Grid)sender;
        marker.IsVisibleChanged -= ShowMacroMarker;
        System.Windows.Shapes.Shape shape;
        if (marker.Name.StartsWith("Brk_", StringComparison.Ordinal))
        {
            shape = new System.Windows.Shapes.Ellipse { Width = 9, Height = 9 };
            shape.SetResourceReference(System.Windows.Shapes.Shape.FillProperty, "ErrorColor");
        }
        else if (marker.Name.StartsWith("Cur_", StringComparison.Ordinal))
        {
            shape = new System.Windows.Shapes.Path { Width = 9, Height = 11, Stretch = Stretch.Uniform,
                Data = Geometry.Parse("M 0,0 L 9,5.5 L 0,11 Z") };
            shape.SetResourceReference(System.Windows.Shapes.Shape.FillProperty, "Accent");
        }
        else
        {
            shape = new System.Windows.Shapes.Path { Width = 13, Height = 11, Stretch = Stretch.Uniform,
                Data = Geometry.Parse("M 1.5,2 L 10.2,2 L 14.2,6 L 10.2,10 L 1.5,10 Z"), StrokeThickness = 1.8,
                Fill = Brushes.Transparent, StrokeLineJoin = PenLineJoin.Round,
                StrokeStartLineCap = PenLineCap.Round, StrokeEndLineCap = PenLineCap.Round };
            shape.SetResourceReference(System.Windows.Shapes.Shape.StrokeProperty, "Accent");
        }
        shape.HorizontalAlignment = HorizontalAlignment.Center;
        shape.VerticalAlignment = VerticalAlignment.Center;
        shape.IsHitTestVisible = false;
        marker.Children.Add(shape);
    }


    [DllImport("user32.dll", SetLastError = true)]
    private static extern bool SetWindowDisplayAffinity(IntPtr hwnd, uint affinity);

    bool _maxBtnPressed = false; // HTMAXBUTTON 不走 WPF IsMouseOver/IsPressed，需在 NC 消息里补 hover/按下底

    // 日志类 TextBox 的追加缓冲。AppendText 只写入 StringBuilder，由 Dispatcher
    // 在帧末统一提交；否则每条日志都要跑一次完整布局，WndProc 长期占用 UI 线程，
    // 高频写入时主进程的投递队列会堆到 1 万条上限。
    private class LogAppendBuf
    {
        public StringBuilder Sb = new StringBuilder();
        public bool Scheduled;
    }

    // 窗口边缘非客户区的带宽（物理像素），由窗口自己的 WindowChrome 缩放带换算。
    // 主界面把 ResizeBorderThickness 改写成 0（MainWindowXaml），这里就返回 0：整圈客户区
    // 都能接鼠标，贴边的按钮/状态栏下沿不再有拖不动的死区，四角缩放改走 cornerCode。
    private int ChromeResizeBandPx()
    {
        try
        {
            if (win == null)
                return 0;
            var chrome = System.Windows.Shell.WindowChrome.GetWindowChrome(win);
            if (chrome == null || !(chrome.ResizeBorderThickness.Left > 0))
                return 0;
            double scale = 1.0;
            try
            {
                var src = PresentationSource.FromVisual(win);
                if (src != null && src.CompositionTarget != null)
                    scale = src.CompositionTarget.TransformToDevice.M11;
            }
            catch { }
            if (!(scale > 0))
                scale = 1.0;
            // +2 吸收 DIP→物理像素的取整：热区宁可比 chrome 的带宽一点，也不能漏，
            // 漏了单边缩放就会从剩下那条缝里钻出来。
            return (int)Math.Ceiling(chrome.ResizeBorderThickness.Left * scale) + 2;
        }
        catch { }
        return 0;
    }

    // 主界面把系统缩放带关成 0。左、右、底边仍留一条可拖的边，宽度按 6 DIP 换成物理像素。
    private int MainEdgeGrabPx()
    {
        double scale = 1.0;
        try
        {
            if (win != null)
            {
                var src = PresentationSource.FromVisual(win);
                if (src != null && src.CompositionTarget != null)
                    scale = src.CompositionTarget.TransformToDevice.M11;
            }
        }
        catch { }
        if (!(scale > 0))
            scale = 1.0;
        return Math.Max(8, (int)Math.Ceiling(6 * scale));
    }

    private const int WS_CAPTION = 0x00C00000;
    private bool customCaption;
    private bool XamlCaptionOnly { get { return customCaption && win.ResizeMode == ResizeMode.NoResize; } }

    // 两种宿主都在显示前识别标题栏，保留编辑器的缩放边框。
    private void PrepareCaption()
    {
        customCaption = win.WindowStyle == WindowStyle.None &&
            (win.FindName("TitleBarRoot") != null || true.Equals(win.Resources["RmtXamlCaptionOnly"]));
        if (XamlCaptionOnly)
            System.Windows.Shell.WindowChrome.SetWindowChrome(win, null);
    }

    private void InstallWindowHook(IntPtr hwnd)
    {
        HwndSource.FromHwnd(hwnd).AddHook(WndProc);
        if (!customCaption) return;
        int style = GetWindowLong(hwnd, -16);
        if ((style & WS_CAPTION) == 0) return;
        SetWindowLong(hwnd, -16, new IntPtr(style & ~WS_CAPTION));
        SetWindowPos(hwnd, IntPtr.Zero, 0, 0, 0, 0, 0x37); // SWP_FRAMECHANGED，不改变位置、大小或激活状态
    }

    private IntPtr WndProc(IntPtr hwnd, int msg, IntPtr wParam, IntPtr lParam, ref bool handled)
    {
        // 使用 XAML 标题栏的窗口不能再加系统标题栏，否则客户区和按钮命中坐标会错开。
        if (msg == 0x007C && unchecked((int)wParam.ToInt64()) == -16 && lParam != IntPtr.Zero
            && customCaption) // WM_STYLECHANGING / GWL_STYLE
        {
            int style = Marshal.ReadInt32(lParam, 4); // STYLESTRUCT.styleNew
            Marshal.WriteInt32(lParam, 4, style & ~WS_CAPTION);
        }
        if (msg == 0x0046) // WM_WINDOWPOSCHANGING
            GuardPanelTitlePosition(lParam);
        // 拖动时把自绘阴影跟紧窗口。系统阴影在直角窗口上会裁掉底边，这里不再靠它。
        if (msg == 0x0047)
        {
            try { RmtWindowFrame.Follow(win); } catch { }
            ScheduleSystemShadow();
        }
        // 异步更新唤醒：HUD 窗口读 HUD 槽，其余窗口读通用指令槽
        if (msg == WmHudText)
        {
            try
            {
                if (_hud != null)
                    HudRefreshFromShared();
                else
                    XamlAsyncRefresh(hwnd, wParam.ToInt32());
            }
            catch { }
            handled = true;
        }
        if (msg == 0x004A)
        {
            try
            {
                var cds = (COPYDATASTRUCT)Marshal.PtrToStructure(lParam, typeof(COPYDATASTRUCT));
                byte[] bytes = new byte[cds.cbData];
                Marshal.Copy(cds.lpData, bytes, 0, cds.cbData);
                string text = Encoding.UTF8.GetString(bytes).TrimEnd('\0');
                if (text.StartsWith("MQUERY3|", StringComparison.Ordinal))
                {
                    handled = true;
                    try { return WriteQueryResult(text); }
                    catch (Exception ex)
                    {
                        LogLine("error", "Engine:Query", winId + " " + ex.GetType().Name + " hr=" + ex.HResult);
                        return IntPtr.Zero;
                    }
                }
                ProcessMessage(hwnd, text);
            }
            catch { }
            handled = true;
        }
        else if (msg == 0x0084) // WM_NCHITTEST
        {
            try
            {
                short px = (short)(lParam.ToInt64() & 0xFFFF);
                short py = (short)((lParam.ToInt64() >> 16) & 0xFFFF);
                if (XamlCaptionOnly)
                {
                    handled = true;
                    return new IntPtr(TitleBarCaptionContains(px, py) ? 2 : 1); // HTCAPTION / HTCLIENT
                }
                // 四角 + 左/右/底边可拖缩放；上边留给标题栏拖动和双击最大化。
                // 主界面 ResizeBorderThickness=0：三边走 MainEdgeGrabPx。
                // 指令窗等仍有 chrome 缩放带：必须回 HTLEFT/RIGHT/BOTTOM，
                // 若回 HTBORDER 就只剩四角能拉（用户反馈「只能斜拉」）。
                bool corner = false;
                int cornerCode = 0;
                int edgeCode = 0;
                try
                {
                    RECT wr;
                    if (GetWindowRect(hwnd, out wr))
                    {
                        int band = ChromeResizeBandPx();
                        // 四角至少 8px：缩放带为 0 的窗口（主界面）也还能拖角缩放；
                        // 高 DPI 下带宽可能超过 8，角区跟着放大。
                        int cornerZone = Math.Max(8, band);
                        bool onLeft = px >= wr.left && px <= wr.left + cornerZone;
                        bool onRight = px >= wr.right - cornerZone && px <= wr.right;
                        bool onTop = py >= wr.top && py <= wr.top + cornerZone;
                        bool onBottom = py >= wr.bottom - cornerZone && py <= wr.bottom;
                        corner = (onLeft || onRight) && (onTop || onBottom);
                        if (corner)
                            cornerCode = onLeft ? (onTop ? 13 : 16) : (onTop ? 14 : 17); // 左上/左下/右上/右下
                        else if (band > 0)
                        {
                            int grab = band;
                            if (px >= wr.left && px <= wr.left + grab)
                                edgeCode = 10; // HTLEFT
                            else if (px >= wr.right - grab && px <= wr.right)
                                edgeCode = 11; // HTRIGHT
                            else if (py >= wr.bottom - grab && py <= wr.bottom)
                                edgeCode = 15; // HTBOTTOM
                        }
                        else
                        {
                            int grab = MainEdgeGrabPx();
                            if (px >= wr.left && px <= wr.left + grab)
                                edgeCode = 10; // HTLEFT
                            else if (px >= wr.right - grab && px <= wr.right)
                                edgeCode = 11; // HTRIGHT
                            else if (py >= wr.bottom - grab && py <= wr.bottom)
                                edgeCode = 15; // HTBOTTOM
                        }
                    }
                }
                catch { }
                var btn = win.FindName("BtnMaximize") as System.Windows.Controls.Button;
                if (btn != null && btn.IsVisible)
                {
                    if (MaxBtnContainsScreen(btn, px, py))
                    {
                        // Win11 分屏要 HTMAXBUTTON，WPF 收不到 IsMouseOver；底色跟最小化/关闭同一套主题
                        SetMaxBtnChrome(btn, true, _maxBtnPressed);
                        handled = true;
                        return new IntPtr(9); // HTMAXBUTTON
                    }
                    else if (!_maxBtnPressed)
                    {
                        SetMaxBtnChrome(btn, false, false);
                    }
                }
                // 四角缩放自己回缩放码，不再依赖 chrome 的缩放带：主界面那条带已经关成 0
                // （见 MainWindowXaml 里对 ResizeBorderThickness 的改写），否则四角就拖不动了。
                if (corner)
                {
                    handled = true;
                    return new IntPtr(cornerCode);
                }
                // 视觉标题栏（DragArea）整段都是拖拽 / 双击最大化区。WindowChrome 只认窗口顶部
                // 一条 DIP 热区，不跟着标题栏实际绘制高度走，标题栏上半截会落在热区外面。
                if (TitleBarCaptionContains(px, py))
                {
                    handled = true;
                    return new IntPtr(2); // HTCAPTION
                }
                // 标题栏其余部分（右侧铬钮区）交回客户区：同一段 DIP 热区会把按钮上半截
                // 当成标题栏，按钮点不动、也出不来悬停高亮。
                if (TitleBarRowContains(px, py))
                {
                    handled = true;
                    return new IntPtr(1); // HTCLIENT
                }
                // 标题栏判完再交给左、右、底边，避免上沿那一截变成缩放、不能拖窗也不能双击最大化。
                if (edgeCode != 0)
                {
                    handled = true;
                    return new IntPtr(edgeCode);
                }
            }
            catch { }
        }
        else if (msg == 0x0020) // WM_SETCURSOR
        {
            try
            {
                // 上边不缩放，保持箭头。左、右、底边的缩放光标交给系统。
                int hitTest = (int)(lParam.ToInt64() & 0xFFFF);
                if (hitTest == 12) // HTTOP
                {
                    IntPtr hArrow = LoadCursor(IntPtr.Zero, 32512); // IDC_ARROW
                    if (hArrow != IntPtr.Zero)
                    {
                        SetCursor(hArrow);
                        handled = true;
                        return new IntPtr(1); // True
                    }
                }
                if (hitTest == 9) // HTMAXBUTTON
                {
                    IntPtr hCursor = LoadCursor(IntPtr.Zero, 32649); // IDC_HAND
                    if (hCursor != IntPtr.Zero)
                    {
                        SetCursor(hCursor);
                        handled = true;
                        return new IntPtr(1); // True
                    }
                }
            }
            catch { }
        }
        else if (msg == 0x02A2 || msg == 0x02A3) // WM_NCMOUSELEAVE or WM_MOUSELEAVE
        {
            try
            {
                var btn = win.FindName("BtnMaximize") as System.Windows.Controls.Button;
                POINT pt;
                // 从客户区进入 HTMAXBUTTON 时也会收到 WM_MOUSELEAVE，不能清掉刚设置的悬停色。
                bool over = btn != null && GetCursorPos(out pt)
                    && MaxBtnContainsScreen(btn, (short)pt.x, (short)pt.y);
                if (!over)
                    _maxBtnPressed = false;
                if (btn != null)
                    SetMaxBtnChrome(btn, over, over && _maxBtnPressed);
            }
            catch { }
        }
        else if (msg == 0x00A1) // WM_NCLBUTTONDOWN
        {
            if (wParam.ToInt32() == 9) // HTMAXBUTTON
            {
                _maxBtnPressed = true;
                try
                {
                    var btn = win.FindName("BtnMaximize") as System.Windows.Controls.Button;
                    if (btn != null)
                        SetMaxBtnChrome(btn, true, true);
                }
                catch { }
                handled = true;
                return IntPtr.Zero;
            }
        }
        else if (msg == 0x00A2) // WM_NCLBUTTONUP
        {
            if (wParam.ToInt32() == 9 || _maxBtnPressed) // HTMAXBUTTON，或按下后在钮外松开
            {
                bool doToggle = _maxBtnPressed;
                _maxBtnPressed = false;
                try
                {
                    var btn = win.FindName("BtnMaximize") as System.Windows.Controls.Button;
                    bool over = false;
                    if (btn != null)
                    {
                        POINT pt;
                        if (GetCursorPos(out pt))
                            over = MaxBtnContainsScreen(btn, (short)pt.x, (short)pt.y);
                        SetMaxBtnChrome(btn, over, false);
                    }
                    if (doToggle && over && win != null)
                        win.Dispatcher.BeginInvoke(new Action(ToggleMaximized));
                }
                catch { }
                handled = true;
                return IntPtr.Zero;
            }
        }
        else if (msg == 0x00A3) // WM_NCLBUTTONDBLCLK
        {
            try
            {
                if (wParam.ToInt32() == 2) // HTCAPTION
                {
                    bool canResize = win.ResizeMode == System.Windows.ResizeMode.CanResize
                        || win.ResizeMode == System.Windows.ResizeMode.CanResizeWithGrip;
                    if (canResize)
                    {
                        // 退出 WndProc 再 Toggle，避免嵌套；不再 Post SC_* 排队（连点会乱序假最大化）。
                        if (win != null)
                            win.Dispatcher.BeginInvoke(new Action(ToggleMaximized));
                        handled = true;
                        return IntPtr.Zero;
                    }
                    // 不可缩放（取色准星等）：WPF 收不到 MouseDoubleClick。
                    SendToAhkAsync("EVENT|" + winId + "|Window|NcDoubleClick|\n");
                }
            }
            catch { }
        }
        else if (msg == 0x0211) // WM_ENTERMENULOOP：系统菜单/弹出菜单打开
        {
            try
            {
                // Topmost / Win32 TOPMOST 窗的系统菜单会被压在窗口下方；菜单期间临时取消置顶
                _restoreTopmostAfterMenu = (win != null && win.Topmost);
                if (win != null)
                {
                    if (win.Topmost)
                        win.Topmost = false;
                    IntPtr h = new WindowInteropHelper(win).Handle;
                    if (h != IntPtr.Zero)
                        SetWindowPos(h, new IntPtr(-2), 0, 0, 0, 0, 0x0001 | 0x0002 | 0x0010); // HWND_NOTOPMOST
                }
                SendToAhkAsync("EVENT|" + winId + "|Window|SysMenu|Open\n");
            }
            catch { }
        }
        else if (msg == 0x0212) // WM_EXITMENULOOP
        {
            try
            {
                if (win != null && _restoreTopmostAfterMenu)
                {
                    win.Topmost = true;
                    IntPtr h = new WindowInteropHelper(win).Handle;
                    if (h != IntPtr.Zero)
                        SetWindowPos(h, new IntPtr(-1), 0, 0, 0, 0, 0x0001 | 0x0002 | 0x0010); // HWND_TOPMOST
                }
                _restoreTopmostAfterMenu = false;
                SendToAhkAsync("EVENT|" + winId + "|Window|SysMenu|Close\n");
            }
            catch { }
        }
        else if (msg == 0x0112)
        { // WM_SYSCOMMAND: SizeToContent must be Manual before DefWindowProc maximizes / sizes.
            int sysCmd = wParam.ToInt32() & 0xFFF0;
            if (sysCmd == 0xF030) // SC_MAXIMIZE
                PrepareMaximizedLayoutConstraints();
            else if (sysCmd == 0xF000 && win != null && win.SizeToContent != SizeToContent.Manual) // SC_SIZE
                win.SizeToContent = SizeToContent.Manual;
        }
        else if (msg == 0x0024)
        { // WM_GETMINMAXINFO
            try
            {
                MINMAXINFO mmi = (MINMAXINFO)Marshal.PtrToStructure(lParam, typeof(MINMAXINFO));
                IntPtr monitor = MonitorFromWindow(hwnd, 2); // MONITOR_DEFAULTTONEAREST
                if (monitor != IntPtr.Zero)
                {
                    MONITORINFO monitorInfo = new MONITORINFO();
                    monitorInfo.cbSize = Marshal.SizeOf(typeof(MONITORINFO));
                    if (!GetMonitorInfo(monitor, ref monitorInfo))
                        return IntPtr.Zero;
                    RECT rcWorkArea = GetMaximizedWorkArea(monitor, monitorInfo);
                    RECT rcMonitorArea = monitorInfo.rcMonitor;
                    mmi.ptMaxPosition.x = Math.Abs(rcWorkArea.left - rcMonitorArea.left);
                    mmi.ptMaxPosition.y = Math.Abs(rcWorkArea.top - rcMonitorArea.top);
                    mmi.ptMaxSize.x = Math.Abs(rcWorkArea.right - rcWorkArea.left);
                    mmi.ptMaxSize.y = Math.Abs(rcWorkArea.bottom - rcWorkArea.top);
                    mmi.ptMaxTrackSize.x = mmi.ptMaxSize.x;
                    mmi.ptMaxTrackSize.y = mmi.ptMaxSize.y;
                }
                Marshal.StructureToPtr(mmi, lParam, true);
            }
            catch { }
        }
        else if (msg == 0x0214)
        { // WM_SIZING：左、右、底边按系统给的矩形改大小；上边仍是标题栏；四角保持宽高比。
            try
            {
                // SizeToContent=Height 会在松手后把窗高拉回内容高，裁切内容出不了滚动条。
                if (win != null && win.SizeToContent != SizeToContent.Manual)
                    win.SizeToContent = SizeToContent.Manual;
                int edge = wParam.ToInt32();
                // 上边（3=top）不参与缩放。左、右、底（1/2/6）不再把矩形拉回原来的大小。
                if (edge == 3)
                {
                    RECT cur;
                    if (GetWindowRect(hwnd, out cur))
                    {
                        Marshal.StructureToPtr(cur, lParam, false);
                        handled = true;
                        return IntPtr.Zero;
                    }
                }
                if (edge == 1 || edge == 2 || edge == 6)
                    return IntPtr.Zero;
                if (win != null && !double.IsNaN(win.Width) && !double.IsNaN(win.Height)
                    && win.Width > 0 && win.Height > 0)
                {
                    RECT rc = (RECT)Marshal.PtrToStructure(lParam, typeof(RECT));
                    double ratio = win.Width / win.Height;
                    int w = rc.right - rc.left;
                    int h = rc.bottom - rc.top;
                    if (w > 0 && h > 0)
                    {
                        // 4=left-top 5=right-top 7=left-bottom 8=right-bottom（四角）
                        bool hasLeft = (edge == 4 || edge == 7);
                        bool hasRight = (edge == 5 || edge == 8);
                        bool hasTop = (edge == 4 || edge == 5);
                        bool hasBottom = (edge == 7 || edge == 8);
                        // 有水平拖拽边时以宽定高，否则以高定宽，保证宽高比恒定
                        int newW, newH;
                        if (hasLeft || hasRight)
                        {
                            newW = w;
                            newH = (int)Math.Round(w / ratio);
                        }
                        else
                        {
                            newH = h;
                            newW = (int)Math.Round(h * ratio);
                        }
                        // 最小尺寸：设计尺寸的 45%（与比例一致），避免缩得过小
                        double minW = Math.Max(280, win.Width * 0.45);
                        double minH = minW / ratio;
                        if (newW < minW)
                        {
                            newW = (int)Math.Round(minW);
                            newH = (int)Math.Round(minW / ratio);
                        }
                        if (newH < minH)
                        {
                            newH = (int)Math.Round(minH);
                            newW = (int)Math.Round(minH * ratio);
                        }
                        if (hasRight) rc.right = rc.left + newW;
                        else if (hasLeft) rc.left = rc.right - newW;
                        if (hasBottom) rc.bottom = rc.top + newH;
                        else if (hasTop) rc.top = rc.bottom - newH;
                        Marshal.StructureToPtr(rc, lParam, false);
                        handled = true;
                        return IntPtr.Zero;
                    }
                }
            }
            catch { }
        }
        else if (msg == 0x020A)
        { // WM_MOUSEWHEEL
            if (win != null && !win.IsEnabled) { handled = true; return IntPtr.Zero; }
            try
            {
                int delta = (short)((wParam.ToInt64() >> 16) & 0xFFFF);
                DependencyObject target = System.Windows.Input.Mouse.DirectlyOver as DependencyObject;

                while (target != null)
                {
                    ScrollViewer sv = target as ScrollViewer;
                    if (sv != null && sv.VerticalScrollBarVisibility == ScrollBarVisibility.Disabled && sv.HorizontalScrollBarVisibility != ScrollBarVisibility.Disabled)
                    {
                        bool canScroll = (delta > 0 && sv.HorizontalOffset > 1.0) || (delta < 0 && (sv.ScrollableWidth - sv.HorizontalOffset) > 1.0);
                        if (canScroll)
                        {
                            sv.ScrollToHorizontalOffset(sv.HorizontalOffset - delta);
                            handled = true;
                            break;
                        }
                    }

                    if (target is System.Windows.Media.Visual || target is System.Windows.Media.Media3D.Visual3D)
                    {
                        target = System.Windows.Media.VisualTreeHelper.GetParent(target);
                    }
                    else
                    {
                        target = LogicalTreeHelper.GetParent(target);
                    }
                }
            }
            catch { }
        }
        else if (msg == 0x020E)
        { // WM_MOUSEHWHEEL
            if (win != null && !win.IsEnabled) { handled = true; return IntPtr.Zero; }
            try
            {
                int delta = (short)((wParam.ToInt64() >> 16) & 0xFFFF);
                DependencyObject target = System.Windows.Input.Mouse.DirectlyOver as DependencyObject;
                while (target != null)
                {
                    ScrollViewer sv = target as ScrollViewer;
                    if (sv != null && sv.HorizontalScrollBarVisibility != ScrollBarVisibility.Disabled)
                    {
                        bool canScroll = (delta < 0 && sv.HorizontalOffset > 1.0) || (delta > 0 && (sv.ScrollableWidth - sv.HorizontalOffset) > 1.0);
                        if (canScroll)
                        {
                            sv.ScrollToHorizontalOffset(sv.HorizontalOffset + delta);
                            handled = true;
                            break;
                        }
                    }
                    if (target is System.Windows.Media.Visual || target is System.Windows.Media.Media3D.Visual3D)
                    {
                        target = System.Windows.Media.VisualTreeHelper.GetParent(target);
                    }
                    else
                    {
                        target = LogicalTreeHelper.GetParent(target);
                    }
                }
            }
            catch { }
        }
        return IntPtr.Zero;
    }

    static bool MaxBtnContainsScreen(System.Windows.Controls.Button btn, short screenX, short screenY)
    {
        Point topLeft = btn.PointToScreen(new Point(0, 0));
        Point bottomRight = btn.PointToScreen(new Point(btn.ActualWidth, btn.ActualHeight));
        return screenX >= topLeft.X && screenX <= bottomRight.X &&
               screenY >= topLeft.Y && screenY <= bottomRight.Y;
    }

    // 屏幕点是否落在视觉标题栏的可拖拽区域（DragArea 的屏幕矩形）。
    // 铬钮（最小化/关闭等，标了 IsHitTestVisibleInChrome）即使画在 DragArea 里面也要能点。
    bool TitleBarCaptionContains(short screenX, short screenY)
    {
        if (win == null) return false;
        var drag = win.FindName("DragArea") as FrameworkElement;
        if (drag == null || !drag.IsVisible || drag.ActualWidth < 1 || drag.ActualHeight < 1)
            return false;
        Point topLeft, bottomRight;
        try
        {
            topLeft = drag.PointToScreen(new Point(0, 0));
            bottomRight = drag.PointToScreen(new Point(drag.ActualWidth, drag.ActualHeight));
        }
        catch { return false; }
        double x0 = Math.Min(topLeft.X, bottomRight.X);
        double y0 = Math.Min(topLeft.Y, bottomRight.Y);
        double x1 = Math.Max(topLeft.X, bottomRight.X);
        double y1 = Math.Max(topLeft.Y, bottomRight.Y);
        if (screenX < x0 || screenX > x1 || screenY < y0 || screenY > y1)
            return false;
        try
        {
            Point local = win.PointFromScreen(new Point(screenX, screenY));
            var hit = win.InputHitTest(local) as DependencyObject;
            int depth = 0;
            while (hit != null && depth++ < 24)
            {
                var input = hit as IInputElement;
                if (input != null && System.Windows.Shell.WindowChrome.GetIsHitTestVisibleInChrome(input))
                    return false;
                DependencyObject parent = null;
                if (hit is Visual || hit is System.Windows.Media.Media3D.Visual3D)
                    parent = VisualTreeHelper.GetParent(hit);
                if (parent == null)
                    parent = LogicalTreeHelper.GetParent(hit);
                hit = parent;
            }
        }
        catch { }
        return true;
    }

    // 视觉标题栏整行（含右侧铬钮区）的屏幕矩形。
    // DragArea 之外的部分要交回客户区：WindowChrome 的 DIP 热区按窗口顶边算、不跟实际标题栏高度走，
    // 不接管的话按钮上半截会被当成标题栏，点不动也不出悬停高亮。
    bool TitleBarRowContains(short screenX, short screenY)
    {
        if (win == null) return false;
        var root = win.FindName("TitleBarRoot") as FrameworkElement;
        if (root == null || !root.IsVisible || root.ActualWidth < 1 || root.ActualHeight < 1)
            return false;
        Point topLeft, bottomRight;
        try
        {
            topLeft = root.PointToScreen(new Point(0, 0));
            bottomRight = root.PointToScreen(new Point(root.ActualWidth, root.ActualHeight));
        }
        catch { return false; }
        double x0 = Math.Min(topLeft.X, bottomRight.X);
        double y0 = Math.Min(topLeft.Y, bottomRight.Y);
        double x1 = Math.Max(topLeft.X, bottomRight.X);
        double y1 = Math.Max(topLeft.Y, bottomRight.Y);
        return screenX >= x0 && screenX <= x1 && screenY >= y0 && screenY <= y1;
    }

    // 最大化钮被标成 HTMAXBUTTON 后 WPF 触发器不走；底色与最小化/关闭使用同一组主题交互色。
    void SetMaxBtnChrome(System.Windows.Controls.Button btn, bool hover, bool pressed)
    {
        Brush brush = System.Windows.Media.Brushes.Transparent;
        try
        {
            string key = pressed ? "MainChromePressBg" : (hover ? "MainChromeHoverBg" : null);
            if (key != null)
            {
                // 主窗口与其它标题栏按钮共用交互色；其它窗口兼容原有资源。
                if (!(btn.TryFindResource(key) is Brush))
                    key = pressed ? "BtnPressBg" : "EditHoverBg";
                Brush found = btn.TryFindResource(key) as Brush;
                if (found != null)
                {
                    // 保持动态资源引用，鼠标悬停期间切换主题也能同步更新。
                    if (!object.ReferenceEquals(btn.Background, found))
                        btn.SetResourceReference(System.Windows.Controls.Control.BackgroundProperty, key);
                    return;
                }
            }
        }
        catch { }
        if (!object.ReferenceEquals(btn.Background, brush))
            btn.Background = brush;
    }

    // 列表只保存指令数据。WPF 虚拟化面板按视口创建 ListBoxItem 和卡片宿主。
    readonly System.Collections.Generic.HashSet<DeferredCard> realizedCards = new System.Collections.Generic.HashSet<DeferredCard>();
    readonly System.Collections.Generic.Stack<CardBorder> freeRows = new System.Collections.Generic.Stack<CardBorder>();
    readonly System.Collections.Generic.Dictionary<string, DeferredCard> cardsById =
        new System.Collections.Generic.Dictionary<string, DeferredCard>(StringComparer.Ordinal);

    sealed class DeferredCard
    {
        public string Tag, Payload;
        public string[] Ids;
        public AhkWpfEngine Owner;
        public ListBox List;
        public bool KeepAlive;
        public UIElement Child;
        public System.Collections.Generic.Dictionary<string, string> Updates;
        public override string ToString() { return Tag; }
    }

    public sealed class MacroCardPresenter : Decorator
    {
        public MacroCardPresenter()
        {
            DataContextChanged += (sender, args) => { Child = null; InvalidateMeasure(); };
        }

        protected override Size MeasureOverride(Size constraint)
        {
            var card = DataContext as DeferredCard;
            if (card == null || card.Owner == null) return new Size();
            var container = ItemsControl.ContainerFromElement(card.List, this) as ListBoxItem;
            if (container != null) container.Tag = card.Tag;
            if (card.Child == null) card.Owner.BuildCard(card);
            if (Child != card.Child && card.Child != null)
            {
                var old = VisualTreeHelper.GetParent(card.Child) as MacroCardPresenter;
                if (old != null) old.Child = null;
                Child = card.Child;
            }
            return base.MeasureOverride(constraint);
        }
    }

    bool DeferCard(ListBox list, string xml, int index = -1)
    {
        if (list == null || list.Name != "MacroTree" || !VirtualizingPanel.GetIsVirtualizing(list)
            || !xml.StartsWith("<ListBoxItem ", StringComparison.Ordinal)) return false;
        var header = System.Text.RegularExpressions.Regex.Match(xml, @"^<ListBoxItem\s[^>]*?\sTag=""(n\d+(?:\+[^""]+)?)""");
        if (!header.Success) return false;
        string id = header.Groups[1].Value;
        string[] ids = { id };
        if (id.Contains("+"))
        {
            // 分栏里的子指令、分支列共用外层卡片。按任一子节点定位时只展开这一张。
            ids = System.Text.RegularExpressions.Regex.Matches(xml, @"\sName=""(?:CardBd|SplitCol)_(n\d+)""")
                .Cast<System.Text.RegularExpressions.Match>().Select(m => m.Groups[1].Value).Distinct().ToArray();
            if (ids.Length == 0) return false;
        }
        QueueCard(list, id, ids, xml, index);
        return true;
    }

    // WPF 通过 IList 随机取行。初始只存紧凑正文，访问、预取或按 ID 修改时才生成卡片。
    // 结构变化前固定原始 ID，后续位置由同一个可观察集合维护。
    sealed class MacroRows : System.Collections.IList, System.Collections.Specialized.INotifyCollectionChanged
    {
        readonly AhkWpfEngine owner;
        readonly ListBox list;
        readonly System.Collections.Generic.List<object> rows = new System.Collections.Generic.List<object>();
        System.Collections.ObjectModel.ObservableCollection<object> edited;
        public event System.Collections.Specialized.NotifyCollectionChangedEventHandler CollectionChanged;

        readonly long idBase;
        public MacroRows(AhkWpfEngine owner, ListBox list, long idBase=0) { this.owner=owner; this.list=list; this.idBase=idBase; }
        public void SeedCard(object card) { rows.Add(card); }
        public void Seed(string payload) { rows.Add(payload); }
        public object this[int index] {
            get {
                if (edited!=null) return edited[index];
                var payload=rows[index] as string;
                if (payload!=null) {
                    string id="n"+(idBase+index+1).ToString(System.Globalization.CultureInfo.InvariantCulture);
                    rows[index]=owner.cardsById[id]=new DeferredCard { Owner=owner, List=list, Tag=id, Payload=payload };
                }
                return rows[index];
            }
            set { throw new NotSupportedException(); }
        }
        public DeferredCard Find(string id) {
            long n;
            if (edited!=null || id.Length<2 || id[0]!='n' || !long.TryParse(id.Substring(1),out n) || n<=idBase || n-idBase>rows.Count) return null;
            var card=(DeferredCard)this[(int)(n-idBase-1)];
            return card.Tag==id ? card : null;
        }
        public System.Collections.IList Edit() {
            if (edited!=null) return edited;
            var all=new System.Collections.ObjectModel.ObservableCollection<object>(this.Cast<object>());
            rows.Clear();
            all.CollectionChanged+=(sender,args)=>{
                var handler=CollectionChanged;
                if(handler!=null)handler(this,args);
            };
            return edited=all;
        }
        public int Count {get{return edited==null?rows.Count:edited.Count;}}
        public int IndexOf(object value) {return edited==null?rows.IndexOf(value):edited.IndexOf(value);}
        public bool Contains(object value) {return IndexOf(value)>=0;}
        public System.Collections.IEnumerator GetEnumerator() {for(int i=0;i<Count;i++)yield return this[i];}
        public void CopyTo(Array dest,int at) {for(int i=0;i<Count;i++)dest.SetValue(this[i],at+i);}
        public bool IsReadOnly {get{return true;}}
        public bool IsFixedSize {get{return false;}}
        public bool IsSynchronized {get{return false;}}
        public object SyncRoot {get{return this;}}
        public int Add(object value) {throw new NotSupportedException();}
        public void Insert(int index,object value) {throw new NotSupportedException();}
        public void Remove(object value) {throw new NotSupportedException();}
        public void RemoveAt(int index) {throw new NotSupportedException();}
        public void Clear() {throw new NotSupportedException();}
    }
    MacroRows pendingMacroRows;
    MacroRows initialMacroRows;
    static System.Collections.IList MutableItems(ItemsControl list)
    {
        var rows = list.ItemsSource as MacroRows;
        return rows != null ? rows.Edit() : list.Items;
    }

    // 长宏追加、删尾和撤销时保留未变的行，避免 TextBox 重新排版整份正文。
    static void SetMacroText(System.Windows.Controls.TextBox box, string value)
    {
        string old = box.Text;
        if (old == value) return;
        int shared = Math.Min(old.Length, value.Length);
        if (shared >= 50000 && Math.Abs(old.Length - value.Length) < 8192)
        {
            int start = 0;
            while (start < shared && old[start] == value[start]) start++;
            if (shared - start < 8192)
            {
                // 从整行边界替换，避免截断 CRLF、代理对或组合字符。
                start = old.LastIndexOf('\n', start - 1) + 1;
                if (shared - start < 8192)
                {
                    int caret = box.CaretIndex;
                    box.Select(start, old.Length - start);
                    box.SelectedText = value.Substring(start);
                    box.Select(Math.Min(caret, value.Length), 0);
                    if (box.Text == value) return;
                }
            }
        }
        box.Text = value;
    }

    // Codes begin at U+0100. Rebuilt trees prefix both row and timeline sequences
    // with the last allocated node number so delayed events cannot target new rows.
    internal static int SeriesStart(string packet, int start, int end, out long idBase)
    {
        idBase=0;
        if (start>=end || packet[start]>='\u0100') return start;
        int colon=packet.IndexOf(':',start,end-start);
        if (colon<=start || colon-start>10 ||
            !long.TryParse(packet.Substring(start,colon-start),System.Globalization.NumberStyles.None,
                System.Globalization.CultureInfo.InvariantCulture,out idBase)) return -1;
        return colon+1;
    }

    void LoadMacroSeries(ListBox list, string data)
    {
        string[] fields = data.Split((char)30);
        string sequence = fields[0];
        if (list.Items.Count != 0 || fields.Length < 2) throw new FormatException("Invalid initial macro rows");
        for (int i=1; i<fields.Length; i++) fields[i] = fields[i].Replace("&amp;", "&");
        long idBase;
        int first=SeriesStart(sequence,0,sequence.Length,out idBase);
        if (first<0 || first>=sequence.Length) throw new FormatException("Invalid macro row sequence");
        var rows = new MacroRows(this,list,idBase);
        for (int i=first; i<sequence.Length;)
        {
            int template = sequence[i++] - 255;
            if (template<1 || template>=fields.Length) throw new FormatException("Invalid macro template");
            int start = i;
            while (i<sequence.Length && sequence[i]>='0' && sequence[i]<='9') i++;
            string payload = fields[template];
            if (i>start) payload += sequence.Substring(start,i-start);
            rows.Seed(payload);
        }
        initialMacroRows = rows;
        list.ItemTemplate = new DataTemplate { VisualTree = new FrameworkElementFactory(typeof(MacroCardPresenter)) };
        list.ItemsSource = rows;
    }

    void QueueCard(ListBox list, string id, string[] ids, string payload, int index)
    {
        if (list.ItemTemplate == null)
            list.ItemTemplate = new DataTemplate { VisualTree = new FrameworkElementFactory(typeof(MacroCardPresenter)) };
        var item = new DeferredCard { Owner = this, List = list, Ids = ids, Payload = payload, Tag = id };
        foreach (string key in ids) cardsById[key] = item;
        if (pendingMacroRows != null && list.Name == "MacroTree" && index < 0)
        {
            pendingMacroRows.SeedCard(item);
            return;
        }
        var items = MutableItems(list);
        if (index < 0 || index >= items.Count) items.Add(item);
        else items.Insert(index, item);
    }

    // Applying keyboard focus can synchronously initialize the input stack. Wait for the
    // first rendered frame and an active window, and never displace a user-selected control.
    ListBox openingTreeFocus;
    void FocusOpeningTree(object sender, EventArgs args)
    {
        var tree = openingTreeFocus;
        if (tree == null) return;
        if (!win.IsActive) {
            win.Activated -= FocusOpeningTree;
            win.Activated += FocusOpeningTree;
            return;
        }
        win.Activated -= FocusOpeningTree;
        openingTreeFocus = null;
        if (tree.IsVisible && tree.IsEnabled && (!win.IsKeyboardFocusWithin || win.IsKeyboardFocused))
            tree.Focus();
    }

    // 预取只覆盖相邻行。滚动后丢弃旧位置的队列，按新视口重新排队。
    void StartCardPrefetch(ListBox tree)
    {
        if (tree == null) return;
        var viewer = BridgeUtil.FindVisualChild<ScrollViewer>(tree);
        if (viewer == null) return;
        var queue = new System.Collections.Generic.Queue<DeferredCard>();
        var release = new System.Collections.Generic.Queue<DeferredCard>();
        var nearby = new System.Collections.Generic.HashSet<DeferredCard>();
        bool scheduled = false;
        Action run = null;
        Action schedule = () =>
        {
            if (scheduled) return;
            scheduled = true;
            tree.Dispatcher.BeginInvoke(System.Windows.Threading.DispatcherPriority.ContextIdle, run);
        };
        Action refresh = () =>
        {
            queue.Clear();
            release.Clear();
            nearby.Clear();
            if (!tree.IsVisible || !tree.IsLoaded || cardsById.Count == 0) return;
            var panel = BridgeUtil.FindVisualChild<VirtualizingStackPanel>(tree);
            if (panel == null || panel.Children.Count == 0) return;
            // 按实际坐标找可见行，
            // 不能把跳转前后两个位置之间的所有行都算进预取范围。
            int first = -1, last = -1;
            foreach (UIElement child in panel.Children)
            {
                var item = child as ListBoxItem;
                if (item == null || item.ActualHeight <= 0) continue;
                double y = item.TranslatePoint(new Point(), viewer).Y;
                if (y >= viewer.ActualHeight || y + item.ActualHeight <= 0) continue;
                int index = tree.ItemContainerGenerator.IndexFromContainer(item);
                if (index < 0) continue;
                if (first < 0 || index < first) first = index;
                if (last < index) last = index;
                var card = item.Content as DeferredCard;
                if (card != null) nearby.Add(card);
            }
            if (first < 0) return;
            int rows = last - first + 1;
            Action<int> add = index =>
            {
                if (index < 0 || index >= tree.Items.Count) return;
                var card = tree.Items[index] as DeferredCard;
                if (card == null || card.Owner == null) return;
                nearby.Add(card);
                if (card.Child == null) queue.Enqueue(card);
            };
            for (int i = 1; i <= (rows + 1) / 2; i++)
            {
                add(last + i);
                if (i <= (rows + 3) / 4) add(first - i);
            }
            foreach (var card in realizedCards)
                if (!card.KeepAlive && !nearby.Contains(card)) release.Enqueue(card);
            nearby.Clear();
            if (queue.Count != 0 || release.Count != 0) schedule();
        };
        run = () =>
        {
            scheduled = false;
            if (!tree.IsVisible || !tree.IsLoaded) return;
            var budget = System.Diagnostics.Stopwatch.StartNew();
            while (budget.ElapsedMilliseconds < 3)
            {
                if (queue.Count != 0) BuildCard(queue.Dequeue());
                else if (release.Count != 0) ReleaseCard(release.Dequeue());
                else break;
            }
            if (queue.Count != 0 || release.Count != 0) schedule();
        };
        // 同高度的插入、删除或重新排序不一定触发 ScrollChanged。等整批布局完成后再算一次。
        bool layoutPending = false;
        Action afterLayout = () =>
        {
            if (layoutPending) return;
            layoutPending = true;
            tree.Dispatcher.BeginInvoke(System.Windows.Threading.DispatcherPriority.Loaded, new Action(() =>
            {
                layoutPending = false;
                refresh();
            }));
        };
        viewer.ScrollChanged += (s, e) => { if (!layoutPending) refresh(); };
        tree.ItemContainerGenerator.ItemsChanged += (s, e) => afterLayout();
        tree.IsVisibleChanged += (s, e) => afterLayout();
        refresh();
    }

    void ForgetCard(DeferredCard card)
    {
        if (card.Ids == null) cardsById.Remove(card.Tag);
        else foreach (string key in card.Ids)
        {
            DeferredCard current;
            if (cardsById.TryGetValue(key, out current) && current == card) cardsById.Remove(key);
        }
        realizedCards.Remove(card);
        card.Updates = null;
        card.Owner = null;
        card.List = null;
        card.Payload = null;
        if (card.Child != null) UnregisterNamesRecursive(card.Child);
    }

    // 列表项始终留在逻辑树中，离开缓存区后只释放可视内容。
    // 拖拽源、获得焦点的行和做过结构修改的分栏保留原控件。
    void ReleaseCard(DeferredCard card)
    {
        if (card.Owner == null || card.Child == null || card.KeepAlive
            || card.Child.IsKeyboardFocusWithin || card.Child.IsMouseCaptureWithin || _tdArmed || _tdActive) return;
        var body = card.Child;
        var presenter = VisualTreeHelper.GetParent(body) as MacroCardPresenter;
        if (presenter != null)
        {
            if (presenter.IsLoaded) return;
            presenter.Child = null;
        }
        _controlCache.Clear();
        UnregisterNamesRecursive(body);
        card.Child = null;
        realizedCards.Remove(card);
        // 仅复用没有展开按钮的普通根行。等待后台图标回填的对象不能转交给其他行。
        if (freeRows.Count < 32 && iconWaiters.Count == 0 && IsPlainRow(card.Payload))
            freeRows.Push((CardBorder)body);
    }

    static bool IsPlainRow(string payload)
    {
        return payload.StartsWith("0|0|", StringComparison.Ordinal) || payload.StartsWith("0|8|", StringComparison.Ordinal);
    }

    void BuildCard(DeferredCard card)
    {
        if (card.Owner == null || card.Child != null || !realizedCards.Add(card)) return;
        string payload = card.Payload;
        try
        {
            FrameworkElement body;
            if (payload.StartsWith("<", StringComparison.Ordinal))
            {
                var item = (ListBoxItem)XamlReader.Parse(payload);
                body = (FrameworkElement)item.Content;
                item.Content = null;
            }
            else
            {
                var row = freeRows.Count > 0 && IsPlainRow(payload) ? freeRows.Pop() : new CardBorder();
                row.Name = "CardBd_" + (card.Ids == null ? card.Tag : card.Ids[0]);
                BuildMacroRow(row, payload);
                body = row;
            }
            RegisterAddedNames(body);
            ApplyUiMetricsTo(body);
            card.Child = body;
            if (card.Updates != null)
                foreach (string update in card.Updates.Values) ProcessSingleMessage(IntPtr.Zero, update, true);
        }
        catch (Exception ex)
        {
            LogLine("error", "Engine:Command", "MacroTree " + (card.Ids == null ? card.Tag : card.Ids[0]) + ": " + ex.Message);
        }
    }

    DeferredCard CardForName(string name)
    {
        if (initialMacroRows == null && cardsById.Count == 0) return null;
        int split = name.IndexOf("_n", StringComparison.Ordinal);
        if (split < 0) return null;
        int end = name.IndexOf('_', split + 1);
        string id = end < 0 ? name.Substring(split + 1) : name.Substring(split + 1, end - split - 1);
        DeferredCard card;
        return cardsById.TryGetValue(id, out card) ? card : initialMacroRows == null ? null : initialMacroRows.Find(id);
    }

    void EnsureCard(string name)
    {
        var card = CardForName(name);
        if (card != null) BuildCard(card);
    }

    // 每个节点属性只保留最后一次赋值。滚动、查询等动作不能回放。
    bool TrackCardUpdate(string name, string property, string message)
    {
        var card = CardForName(name);
        if (card == null) return false;
        if (name.StartsWith("SplitItems_", StringComparison.Ordinal))
        {
            card.KeepAlive = true;
            return false;
        }
        if (property != "Background" && property != "Opacity" && property != "Visibility" && property != "Text")
            return false;
        if (card.Updates == null) card.Updates = new System.Collections.Generic.Dictionary<string, string>();
        card.Updates[name + "|" + property] = message;
        return card.Child == null;
    }

    void RegisterAddedNames(object element)
    {
        var visited = new System.Collections.Generic.HashSet<object>();
        Action<object> registerNames = null;
        registerNames = new Action<object>((object obj) =>
        {
            if (obj == null || !visited.Add(obj)) return;
            CompleteMacroCard(obj);
            var fe = obj as FrameworkElement;
            if (fe != null)
            {
                InitChatMediaElement(fe);
                // Detached chat menus are outside the logical tree. Register once
                // rather than walking the entire history for every menu binding.
                if ((fe is RichTextBox || fe.Name.StartsWith("Ai", StringComparison.Ordinal))
                    && fe.ReadLocalValue(FrameworkElement.ContextMenuProperty) is ContextMenu)
                    registerNames(fe.ContextMenu);
                if (!string.IsNullOrEmpty(fe.Name))
                {
                    try {
                        var ns = NameScope.GetNameScope(win);
                        // 注意：此处不要再写日志。registerNames 会遍历整棵已存在的树，
                        // 每插一个控件就 O(n) 次文件打开/写/关闭，整体 O(n^2)，
                        // 是开窗和动态加控件卡顿的主要来源（曾把 AhkWpfDebug.log 灌到 4.7MB）。
                        if (ns != null) {
                            if (ns.FindName(fe.Name) != null) ns.UnregisterName(fe.Name);
                            ns.RegisterName(fe.Name, fe);
                        } else {
                            if (win.FindName(fe.Name) != null) win.UnregisterName(fe.Name);
                            win.RegisterName(fe.Name, fe);
                        }
                    } catch (Exception ex) {
                        try {
                            LogLine("error", "Engine:Command",
                                "RegisterName Error for " + fe.Name + ": " + ex.ToString());
                        } catch { }
                    }
                }
                // 无 Name 的元素不再逐个写日志（同上是 O(n^2) 写盘炸弹，且无意义）
            }
            var dobj = obj as DependencyObject;
            if (dobj != null)
            {
                foreach (object child in System.Windows.LogicalTreeHelper.GetChildren(dobj))
                {
                    registerNames(child);
                }
                var cc = dobj as System.Windows.Controls.ContentControl;
                if (cc != null && cc.Content != null) registerNames(cc.Content);
                var dec = dobj as System.Windows.Controls.Decorator;
                if (dec != null && dec.Child != null) registerNames(dec.Child);
                var panel = dobj as System.Windows.Controls.Panel;
                if (panel != null)
                {
                    foreach (UIElement c in panel.Children) registerNames(c);
                }
                var ic = dobj as ItemsControl;
                if (ic != null)
                {
                    foreach (object item in ic.Items) registerNames(item);
                }
            }
        });
        registerNames(element);
    }

    // 直接向本次请求的映射写入结果，避免同步查询时反向 SendMessage 超时丢包。
    private IntPtr WriteQueryResult(string text)
    {
        string[] fields = text.Split(new[] { '|' }, 4);
        int capacity;
        if (fields.Length != 4 || !int.TryParse(fields[2], out capacity)) return IntPtr.Zero;
        string mapName = "RMT_XQ_" + winId + "_" + fields[1];
        IntPtr map = OpenFileMappingW(AsyncMapWrite, false, mapName);
        if (map == IntPtr.Zero) throw new System.ComponentModel.Win32Exception();
        try
        {
            string query = fields[3].Replace("&#x0A;", "\n").Replace("&#x0D;", "\r");
            string stateData;
            if (query.Trim() == "*")
            {
                stateData = CollectState();
            }
            else
            {
                string[] names = query.Split(',');
                var values = new StringBuilder();
                foreach (string name in names)
                {
                    string key = name.Trim();
                    if (key == "Window>UiVisualScale" || key == "Window>UiBaseVisualScale"
                        || key == "Window>UiBaseWidth" || key == "Window>UiBaseHeight")
                    {
                        double scale;
                        if (key == "Window>UiBaseWidth" || key == "Window>UiBaseHeight")
                            scale = GetUiBaseDimension(key == "Window>UiBaseWidth");
                        else
                        {
                            scale = GetUiVisualScale();
                            if (key == "Window>UiBaseVisualScale") scale /= _uiScaleFactor;
                        }
                        values.Append(key + "=" + BridgeUtil.LengthPrefix(scale.ToString(System.Globalization.CultureInfo.InvariantCulture)) + "\n");
                    }
                    else values.Append(CollectStateFor(new[] { name }));
                }
                stateData = values.ToString();
            }
            byte[] bytes = Encoding.UTF8.GetBytes(stateData);
            int size = checked(bytes.Length + 1);
            // 映射不足时不写入部分数据，宿主按实际长度扩容再读。
            if (size > capacity) return new IntPtr(size);
            IntPtr view = MapViewOfFile(map, AsyncMapWrite, 0, 0, new UIntPtr((uint)size));
            if (view == IntPtr.Zero) throw new System.ComponentModel.Win32Exception();
            try
            {
                Marshal.Copy(bytes, 0, view, bytes.Length);
                Marshal.WriteByte(view, bytes.Length, 0);
                return new IntPtr(size);
            }
            finally { UnmapViewOfFile(view); }
        }
        finally { CloseHandle(map); }
    }

    private void ProcessMessage(IntPtr hwnd, string text)
    {
        string[] lines = text.Split(new[] { '\n' }, StringSplitOptions.RemoveEmptyEntries);
        // 首帧已使用最终色。跳过被窗口主题覆盖的基础色，避免整棵树反复更新动态资源。
        if (lines.Length > 0 && lines[0] == "Window|InitialBatch")
        {
            var seen = new System.Collections.Generic.HashSet<string>(StringComparer.Ordinal);
            for (int i = lines.Length - 1; i > 0; --i)
            {
                if (!lines[i].StartsWith("Resource|", StringComparison.Ordinal)) continue;
                string[] fields = lines[i].Split(new[] { '|' }, 3);
                if (fields.Length != 3) continue;
                if (!System.Text.RegularExpressions.Regex.IsMatch(fields[2], @"\A#[0-9A-Fa-f]{6}([0-9A-Fa-f]{2})?\z"))
                    seen.Remove(fields[1]);
                else if (!seen.Add(fields[1]))
                    lines[i] = null;
            }
            lines[0] = null;
        }
        // 批量消息（AHK 侧的 BatchUpdate，典型是主题的 ~30 条 Resource）走一次布局合并：
        // 每条 win.Resources[key] = value 都会让整棵树重新求值，30 条串着跑就是几百毫秒。
        // DisableProcessing 让这些失效只结算一次，语义不变。
        bool bulk = lines.Length > 1;
        System.Windows.Threading.DispatcherProcessingDisabled scope = default(System.Windows.Threading.DispatcherProcessingDisabled);
        if (bulk)
        {
            try { scope = System.Windows.Threading.Dispatcher.CurrentDispatcher.DisableProcessing(); }
            catch { bulk = false; }
        }
        try
        {
            foreach (string line in lines)
            {
                if (line == null) continue;
                try
                {
                    ProcessSingleMessage(hwnd, line);
                }
                catch (Exception ex)
                {
                    if (EnableLogging)
                    {
                        try { LogLine("error", "Engine:Command", "ProcessMessage line failed: " + line + " => " + ex.Message); } catch { }
                    }
                }
            }
        }
        finally
        {
            if (bulk)
            {
                try { scope.Dispose(); } catch { }
            }
        }
    }

    private void ProcessSingleMessage(IntPtr hwnd, string text, bool replay = false)
    {
        string[] parts = text.Split(new[] { '|' }, 3);
        if (parts.Length < 2) return;
        if (parts.Length > 2)
        {
            parts[2] = parts[2].Replace("&#x0A;", "\n").Replace("&#x0D;", "\r");
        }

        if (parts[0] == "Window" && parts[1] == "CompletePanelPosition")
        {
            if (firstFrame != null) firstFrame.CompletePanelPosition();
            return;
        }

        if (parts[0] == "Window" && parts[1] == "AsyncAttach")
        {
            // 该窗口改用共享内存直写：写入后只发一条唤醒消息，不等回执。
            // 适用于指令流水这类每秒数十次、单次载荷较小的更新。
            XamlAttachAsync(parts.Length > 2 ? parts[2] : "");
            return;
        }

        if (parts[0] == "Window" && parts[1] == "WindowState" && parts.Length >= 3)
        {
            ApplyRequestedWindowState(parts[2]);
            return;
        }
        if (parts[0] == "Window" && parts[1] == "ApplyUiScale")
        {
            double factor;
            if (parts.Length == 3 && double.TryParse(parts[2], System.Globalization.NumberStyles.Float,
                System.Globalization.CultureInfo.InvariantCulture, out factor)) ApplyUiScale(factor);
            return;
        }

        // Developer-only form-icon preview: update existing labels without rebuilding windows.
        if (parts[0] == "Window" && parts[1] == "PreviewFormGlyph" && parts.Length >= 3)
        {
            string[] values = parts[2].Split(new[] { '|' }, 3);
            if (values.Length != 3) return;
            string tag = "RmtFormGlyph:" + values[0];
            bool filled = values[1] == "fill";
            var geometry = Geometry.Parse(values[2]);
            if (geometry.CanFreeze) geometry.Freeze();
            var visited = new System.Collections.Generic.HashSet<DependencyObject>();
            Action<DependencyObject> apply = node =>
            {
                if (!visited.Add(node)) return;
                var path = node as System.Windows.Shapes.Path;
                if (path == null || !string.Equals(path.Tag as string, tag, StringComparison.Ordinal)) return;
                path.Data = geometry;
                var color = new System.Windows.Data.Binding
                {
                    Path = new PropertyPath("(0)", TextElement.ForegroundProperty),
                    RelativeSource = new System.Windows.Data.RelativeSource(System.Windows.Data.RelativeSourceMode.Self)
                };
                if (filled)
                {
                    path.ClearValue(System.Windows.Shapes.Shape.StrokeProperty);
                    path.StrokeThickness = 0;
                    System.Windows.Data.BindingOperations.SetBinding(path, System.Windows.Shapes.Shape.FillProperty, color);
                }
                else
                {
                    path.Fill = Brushes.Transparent;
                    path.StrokeThickness = 2;
                    path.StrokeStartLineCap = PenLineCap.Round;
                    path.StrokeEndLineCap = PenLineCap.Round;
                    path.StrokeLineJoin = PenLineJoin.Round;
                    System.Windows.Data.BindingOperations.SetBinding(path, System.Windows.Shapes.Shape.StrokeProperty, color);
                }
            };
            WalkLogicalTree(win, apply);
            WalkVisualTree(win, apply);
            return;
        }

        if (parts[0] == "Window" && parts[1] == "InitialUpdateComplete")
        {
            if (firstFrame != null) firstFrame.CompleteInitialization();
            return;
        }

        // 状态栏：采样、读数、明细与悬停/钉住都在引擎进程内完成（见 StatusBarHost.cs）。
        // AHK 只发三条：启停、下载/通知计数、运行中宏的标签 —— 都是它才知道的状态。
        // 停止不在这条协议里：窗口 Closed 时引擎自己收（此刻同步投递会和引擎互相等待）。
        if (parts[0] == "Window" && parts[1] == "StatusExtensionFlight")
        {
            AnimateStatusExtensionFlight(parts.Length > 2 ? parts[2] : "");
            return;
        }
        if (parts[0] == "Window" && parts[1] == "StatusBarStart")
        {
            StartStatusBar();
            return;
        }
        if (parts[0] == "Window" && parts[1] == "StatusBarCounts")
        {
            SetStatusBarCounts(parts.Length > 2 ? parts[2] : "");
            return;
        }
        if (parts[0] == "Window" && parts[1] == "StatusBarLabels")
        {
            SetStatusBarLabels(parts.Length > 2 ? parts[2] : "");
            return;
        }
        if (parts[0] == "Window" && parts[1] == "StatusBarLocale")
        {
            SetStatusBarLocale(parts.Length > 2 ? parts[2] : "");
            return;
        }

        // 释放 UI 线程级鼠标捕获。捕获泄漏会让同一引擎里的其它窗口全部收不到点击
        // （表现为窗口关不掉、按钮点不动），拖拽结束/取消时由 AHK 主动补一刀。
        if (parts[0] == "Window" && parts[1] == "ReleaseCapture")
        {
            try { System.Windows.Input.Mouse.Capture(null); } catch { }
            return;
        }

        // CONFIG: runtime configuration changes
        // Format: CONFIG|Key|Value
        if (parts[0] == "CONFIG" && parts.Length >= 3)
        {
            if (parts[1] == "LightweightEvents")
            {
                LightweightEvents = parts[2] == "1" || parts[2].ToLower() == "true";
            }
            else if (parts[1] == "MouseMoveReport")
            {
                // 窗口级鼠标移动回传开关（控件级不受影响）。见 EventSystem.ReportWindowMouseMove。
                ReportWindowMouseMove = parts[2] == "1" || parts[2].ToLower() == "true";
            }
            return;
        }

        // HUD：「输出 → 悬浮显示」的窗口侧实现，见 HudHost.cs。
        // 布局、尺寸、定位、跟随均在引擎侧；AHK 只下发文本与锚点配置。
        // Format: HUD|Bind|mode;anchor;x;y;targetHwnd;maxWidth  /  HUD|Text|<内容>
        if (parts[0] == "HUD")
        {
            HudProcess(parts[1], parts.Length > 2 ? parts[2] : "");
            return;
        }

        // DEVTOOLS: Chrome-like developer tools hooks
        // Format: DEVTOOLS|Command|Arg
        if (parts[0] == "DEVTOOLS")
        {
            if (parts[1] == "GetTree")
            {
                string treeData = SerializeVisualTree(win);
                SendToAhk("EVENT|" + winId + "|Engine|DevToolsTree|" + BridgeUtil.LengthPrefix(treeData) + "\n");
            }
            else if (parts[1] == "Highlight" && parts.Length >= 3)
            {
                string elementName = parts[2];
                FrameworkElement element = null;
                if (elementName == "Window")
                {
                    element = win;
                }
                else if (!string.IsNullOrEmpty(elementName))
                {
                    element = FindElementByHash(win, elementName);
                    if (element == null)
                    {
                        element = win.FindName(elementName) as FrameworkElement;
                    }
                    if (element == null)
                    {
                        element = FindLogicalNodeDeep(win, elementName) as FrameworkElement;
                    }
                    if (element == null)
                    {
                        WalkVisualTree(win, (DependencyObject d) =>
                        {
                            if (element != null) return;
                            var fe = d as FrameworkElement;
                            if (fe != null && fe.Name == elementName)
                            {
                                element = fe;
                            }
                        });
                    }
                }

                SetHighlight(element, element != null);
            }
            else if (parts[1] == "GetProps" && parts.Length >= 3)
            {
                string elementName = parts[2];
                FrameworkElement element = null;
                if (elementName == "Window")
                {
                    element = win;
                }
                else if (!string.IsNullOrEmpty(elementName))
                {
                    element = FindElementByHash(win, elementName);
                    if (element == null)
                    {
                        element = win.FindName(elementName) as FrameworkElement;
                    }
                    if (element == null)
                    {
                        element = FindLogicalNodeDeep(win, elementName) as FrameworkElement;
                    }
                    if (element == null)
                    {
                        WalkVisualTree(win, (DependencyObject d) =>
                        {
                            if (element != null) return;
                            var fe = d as FrameworkElement;
                            if (fe != null && fe.Name == elementName)
                            {
                                element = fe;
                            }
                        });
                    }
                }

                if (element != null)
                {
                    string propsData = InspectElementProperties(element);
                    SendToAhk("EVENT|" + winId + "|Engine|DevToolsProps|" + BridgeUtil.LengthPrefix(elementName + "\n" + propsData) + "\n");
                }
            }
            return;
        }

        if (parts[0] == "AppWindow" && parts[1] == "InspectMode" && parts.Length >= 3)
        {
            _isInspectMode = parts[2] == "1" || parts[2].ToLower() == "true";
            if (_isInspectMode)
            {
                _lastHighlightedElement = null;
                win.PreviewMouseMove -= Win_InspectMouseMove;
                win.PreviewMouseDown -= Win_InspectMouseDown;
                win.PreviewMouseMove += Win_InspectMouseMove;
                win.PreviewMouseDown += Win_InspectMouseDown;
                win.Cursor = System.Windows.Input.Cursors.Cross;
            }
            else
            {
                win.PreviewMouseMove -= Win_InspectMouseMove;
                win.PreviewMouseDown -= Win_InspectMouseDown;
                win.Cursor = System.Windows.Input.Cursors.Arrow;
                SetHighlight(win, false);
            }
            return;
        }

        if (parts.Length < 3) return;
        // 必须在拥有 HWND 的 WPF 进程调用；取色准星的可拖拽底层不能污染屏幕采样。
        if (parts[0] == "Window" && parts[1] == "ExcludeFromCapture")
        {
            var captureHwnd = new WindowInteropHelper(win).Handle;
            uint affinity = string.Equals(parts[2], "True", StringComparison.OrdinalIgnoreCase) ? 0x11u : 0u;
            if (!SetWindowDisplayAffinity(captureHwnd, affinity))
                throw new System.ComponentModel.Win32Exception(Marshal.GetLastWin32Error());
            return;
        }
        if (parts[0] == "Window" && parts[1] == "DWM")
        {
            string[] p = parts[2].Split(',');
            int backdrop = int.Parse(p[0]), dark = int.Parse(p[1]);
            win.Resources["DWM_Backdrop"] = backdrop;
            win.Resources["DWM_Dark"] = dark;
            if (win.AllowsTransparency) return; // Do not apply DWM backdrop / colors that clobber transparency!

            DwmSetWindowAttribute(hwnd, 20, ref dark, 4);
            DwmSetWindowAttribute(hwnd, 38, ref backdrop, 4);
            int borderColor = -2; // DWMWA_COLOR_NONE (0xFFFFFFFE)
            DwmSetWindowAttribute(hwnd, 34, ref borderColor, 4);

            // COLOR_NONE 会在直角窗口上把底部阴影一起裁掉。Schedule 里按窗口形状再决定要不要改回。
            _systemShadowSig = null;
            ScheduleSystemShadow();
        }
        else if (parts[0] == "Window" && parts[1] == "ResizeMode")
        {
            try
            {
                if (parts[2].ToLower() == "noresize" || parts[2] == "0")
                {
                    win.ResizeMode = System.Windows.ResizeMode.NoResize;
                    var chrome = System.Windows.Shell.WindowChrome.GetWindowChrome(win);
                    if (chrome != null)
                    {
                        chrome.ResizeBorderThickness = new Thickness(0);
                    }
                }
                else
                {
                    win.ResizeMode = System.Windows.ResizeMode.CanResize;
                    var chrome = System.Windows.Shell.WindowChrome.GetWindowChrome(win);
                    if (chrome != null)
                    {
                        double val = 0;
                        if (win.Resources.Contains("GlassFrameThicknessVal"))
                        {
                            val = (double)win.Resources["GlassFrameThicknessVal"];
                        }
                        if (val == 0)
                        {
                            chrome.ResizeBorderThickness = win.AllowsTransparency ? new Thickness(0) : new Thickness(6);
                        }
                        else
                        {
                            chrome.ResizeBorderThickness = new Thickness(0);
                        }
                    }
                }
                _systemShadowSig = null;
                ScheduleSystemShadow();
            }
            catch { }
        }
        else if (parts[0] == "Window" && parts[1] == "NativeOwner")
        {
            try
            {
                IntPtr ownerHwnd = new IntPtr(long.Parse(parts[2]));
                if (ownerHwnd != IntPtr.Zero)
                {
                    win.Resources["OriginalNativeOwner"] = ownerHwnd;
                }
                IntPtr hwndVal = new WindowInteropHelper(win).Handle;
                if (hwndVal != IntPtr.Zero)
                {
                    SetWindowLong(hwndVal, -8, ownerHwnd);
                }
                InheritWindowIconAndTitle(win, parts[2]);
            }
            catch { }
        }
        else if (parts[0] == "Window" && parts[1] == "GlassFrameThickness")
        {
            var chrome = System.Windows.Shell.WindowChrome.GetWindowChrome(win);
            if (chrome != null)
            {
                double val = double.Parse(parts[2], System.Globalization.CultureInfo.InvariantCulture);
                win.Resources["GlassFrameThicknessVal"] = val;
                if (val == 0)
                {
                    chrome.GlassFrameThickness = new Thickness(0);
                    chrome.ResizeBorderThickness = win.AllowsTransparency ? new Thickness(0) : new Thickness(6);
                }
                else if (val < 0)
                {
                    // -1 表示要阴影。阴影由 RmtWindowFrame 画，GlassFrame 保持 0，
                    // 避免整窗玻璃闪紫，也避免直角窗口把底部系统阴影裁掉。
                    chrome.ResizeBorderThickness = new Thickness(0);
                }
                else
                {
                    chrome.GlassFrameThickness = new Thickness(val);
                    chrome.ResizeBorderThickness = new Thickness(0);
                }
                _systemShadowSig = null;
                ApplySystemShadow(win);
                UpdateSnapState(win);
            }
        }
        else if (parts[0] == "Window" && parts[1] == "ApplyVisibilityStyles")
        {
            try
            {
                string[] sub = parts[2].Split(',');
                bool showInAltTab = sub[0] == "1";
                bool showInTaskbar = sub[1] == "1";

                IntPtr hwndVal = new WindowInteropHelper(win).Handle;
                if (hwndVal != IntPtr.Zero)
                {
                    bool wasVisible = IsWindowVisible(hwndVal);
                    if (wasVisible)
                    {
                        ShowWindow(hwndVal, 0); // SW_HIDE = 0
                    }

                    IntPtr originalOwner = IntPtr.Zero;
                    if (win.Resources.Contains("OriginalNativeOwner"))
                    {
                        originalOwner = (IntPtr)win.Resources["OriginalNativeOwner"];
                    }

                    if (showInAltTab)
                    {
                        SetWindowLong(hwndVal, -8, IntPtr.Zero);
                    }
                    else
                    {
                        SetWindowLong(hwndVal, -8, originalOwner);
                    }

                    int exStyle = GetWindowLong(hwndVal, -20); // GWL_EXSTYLE = -20
                    if (showInAltTab && showInTaskbar)
                    {
                        exStyle &= ~0x80; // Remove WS_EX_TOOLWINDOW
                        exStyle |= 0x40000; // Add WS_EX_APPWINDOW
                    }
                    else if (showInAltTab && !showInTaskbar)
                    {
                        exStyle &= ~0x80; // Remove WS_EX_TOOLWINDOW
                        exStyle &= ~0x40000; // Remove WS_EX_APPWINDOW
                    }
                    else if (!showInAltTab && showInTaskbar)
                    {
                        exStyle &= ~0x80; // Remove WS_EX_TOOLWINDOW
                        exStyle &= ~0x40000; // Remove WS_EX_APPWINDOW
                    }
                    else
                    { // !showInAltTab && !showInTaskbar
                        exStyle &= ~0x40000; // Remove WS_EX_APPWINDOW
                        exStyle |= 0x80; // Add WS_EX_TOOLWINDOW
                    }

                    SetWindowLong(hwndVal, -20, new IntPtr(exStyle));

                    SetTaskbarPresence(hwndVal, showInTaskbar);
                    RmtTaskbarGroup.Refresh();

                    SetWindowPos(hwndVal, IntPtr.Zero, 0, 0, 0, 0, 0x0037); // SWP_FRAMECHANGED | SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_NOZORDER

                    if (wasVisible)
                    {
                        ShowWindow(hwndVal, 8); // SW_SHOWNA = 8
                    }

                    // Re-apply DWM attributes after recreate
                    if (!win.AllowsTransparency && win.Resources.Contains("DWM_Backdrop") && win.Resources.Contains("DWM_Dark"))
                    {
                        int backdrop = (int)win.Resources["DWM_Backdrop"];
                        int dark = (int)win.Resources["DWM_Dark"];
                        DwmSetWindowAttribute(hwndVal, 20, ref dark, 4);
                        DwmSetWindowAttribute(hwndVal, 38, ref backdrop, 4);
                        int borderColor = -2; // DWMWA_COLOR_NONE
                        DwmSetWindowAttribute(hwndVal, 34, ref borderColor, 4);
                    }

                    _systemShadowSig = null;
                    UpdateSnapState(win);
                }
            }
            catch { }
        }
        else if (parts[0] == "Window" && parts[1] == "ApplyFonts")
        {
            // 主题字体运行时应用（改主题字体后立即生效，无需重开窗口）：
            //   Window|ApplyFonts|字体|字号增量|字重数值(100-900)|清晰度(1=标准 2=锐利 3=极锐利)|字号下限
            // 字体/字重/清晰度按绝对值设置（窗口根，未显式设置的元素继承）；
            // 字号按「增量」逐元素平移，且不低于字号下限（主题字体大小）。
            try
            {
                string[] seg = parts[2].Split('|');
                string family = seg.Length > 0 ? seg[0] : "";
                double delta = 0;
                double dd;
                if (seg.Length > 1 && double.TryParse(seg[1], System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture, out dd))
                    delta = dd;
                bool hasWeight = seg.Length > 2 && !string.IsNullOrEmpty(seg[2]);
                FontWeight weight = FontWeights.Normal;
                if (hasWeight)
                {
                    try { weight = (FontWeight)new FontWeightConverter().ConvertFromString(seg[2]); } catch { }
                }
                int clarity = 2;
                int cc;
                if (seg.Length > 3 && int.TryParse(seg[3], out cc))
                    clarity = cc;
                double minSize = 6;
                double md;
                if (seg.Length > 4 && double.TryParse(seg[4], System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture, out md))
                    minSize = Math.Max(6, md);
                if (!string.IsNullOrEmpty(family))
                    win.SetValue(TextElement.FontFamilyProperty, new System.Windows.Media.FontFamily(family));
                if (hasWeight)
                    win.SetValue(TextElement.FontWeightProperty, weight);
                // 清晰度：1=标准(Ideal) 2=锐利(Display) 3=极锐利(Display+Aliased)
                if (clarity == 1)
                    win.SetValue(TextOptions.TextFormattingModeProperty, TextFormattingMode.Ideal);
                else
                    win.SetValue(TextOptions.TextFormattingModeProperty, TextFormattingMode.Display);
                if (clarity == 3)
                    win.SetValue(TextOptions.TextRenderingModeProperty, TextRenderingMode.Aliased);
                else
                    win.SetValue(TextOptions.TextRenderingModeProperty, TextRenderingMode.ClearType);
                // 只缩放「非继承」字号（Local / Style / Template），避免子元素把已放大的父级再加一遍。
                // 逻辑树覆盖 ComboBoxItem（下拉未展开也在），视觉树覆盖模板内 ContentPresenter（Tab/GroupBox 标题）。
                var seen = new System.Collections.Generic.HashSet<System.Windows.DependencyObject>();
                // 同一轮字体更新中复用祖先的标题栏判定，窗口重排后不保留引用。
                var titleNodes = new System.Collections.Generic.Dictionary<DependencyObject, bool>();
                System.Action<System.Windows.DependencyObject> apply = (node) =>
                {
                    if (node == null || !seen.Add(node))
                        return;
                    if (IsInTitleBar(node, titleNodes, 0) || IsTitleChromeNamed(node))
                    {
                        ApplyTitleBarNode(node, minSize);
                        return;
                    }
                    try
                    {
                        var src = DependencyPropertyHelper.GetValueSource(node, TextElement.FontSizeProperty);
                        double useSize = minSize;
                        bool skipFont = src.IsExpression
                            || src.BaseValueSource == BaseValueSource.Inherited
                            || src.BaseValueSource == BaseValueSource.Default
                            || src.BaseValueSource == BaseValueSource.Unknown;
                        object v = node.GetValue(TextElement.FontSizeProperty);
                        if (v is double && !double.IsNaN((double)v))
                        {
                            bool customFont = IsUIMacroCustomFont(node);
                            useSize = skipFont
                                ? Math.Max(minSize, (double)v)
                                : (customFont
                                    ? (double)v
                                    : Math.Max(minSize, (double)v + delta));
                            if (!skipFont && Math.Abs(useSize - (double)v) > 0.01)
                                node.SetValue(TextElement.FontSizeProperty, useSize);
                        }
                        FitControlHeightToFont(node, useSize);
                        FluentIconTypography.Apply(node);
                    }
                    catch { }
                };
                apply(win);
                WalkLogicalTree(win, apply);
                WalkVisualTree(win, apply);
            }
            catch { }
        }
        else if (parts[0] == "Resource")
        {
            // 值没变就整条跳过：开一次窗会把同一批主题色重发一遍，重写 window.Resources /
            // 应用级字典都要让整棵树重新求值 DynamicResource（实测一次开窗几百毫秒）。
            // 带副作用的键（半径、滚动条宽）不在此列，照旧走完整流程。
            if (parts[1] != "WindowRadius" && parts[1] != "PanelRadius"
                && parts[1] != "BaseWindowRadius" && parts[1] != "ScrollBarWidth"
                && AhkWpfEngine.WindowResourceUnchanged(win, parts[1], parts[2]))
                return;
            string[] rParts = parts[2].Split(new[] { ':' }, 2);
            if (rParts.Length == 2 && (rParts[0] == "Brush" || rParts[0] == "Thickness" || rParts[0] == "CornerRadius" || rParts[0] == "Double"))
            {
                string type = rParts[0];
                string val = rParts[1];
                if (type == "Brush") win.Resources[parts[1]] = new System.Windows.Media.BrushConverter().ConvertFromString(val);
                else if (type == "Thickness") win.Resources[parts[1]] = new System.Windows.ThicknessConverter().ConvertFromString(val);
                else if (type == "CornerRadius")
                {
                    if (parts[1] == "WindowRadius")
                    {
                        SetWindowResourceIfChanged(win, "BaseWindowRadius", new System.Windows.CornerRadiusConverter().ConvertFromString(val));
                        if (Application.Current != null && !win.Title.StartsWith("Developer Tools - ")) AhkWpfEngine.SetAppResource("BaseWindowRadius", win.Resources["BaseWindowRadius"]);
                        UpdateSnapState(win);
                    }
                        else
                        {
                            win.Resources[parts[1]] = new System.Windows.CornerRadiusConverter().ConvertFromString(val);
                            if (parts[1] == "PanelRadius")
                                UpdateSnapState(win);
                        }
                }
                else if (type == "Double") win.Resources[parts[1]] = double.Parse(val, System.Globalization.CultureInfo.InvariantCulture);
            }
            else
            {
                try
                {
                    win.Resources[parts[1]] = new System.Windows.Media.BrushConverter().ConvertFromString(parts[2]);
                }
                catch
                {
                    try
                    {
                        win.Resources[parts[1]] = new System.Windows.CornerRadiusConverter().ConvertFromString(parts[2]);
                    }
                    catch
                    {
                        try
                        {
                            win.Resources[parts[1]] = new System.Windows.ThicknessConverter().ConvertFromString(parts[2]);
                        }
                        catch
                        {
                            try
                            {
                                win.Resources[parts[1]] = double.Parse(parts[2], System.Globalization.CultureInfo.InvariantCulture);
                            }
                            catch { }
                        }
                    }
                }
            }
            if (Application.Current != null && !win.Title.StartsWith("Developer Tools - ")
                && win.Resources.Contains(parts[1]))
            {
                object synced = win.Resources[parts[1]];
                if (!(synced is System.Windows.Style) && !(synced is FrameworkTemplate))
                    AhkWpfEngine.SetAppResource(parts[1], synced);
            }
            if (parts[1] == "WindowBorderBrush" || parts[1] == "ControlBorder" || parts[1] == "GroupStroke"
                || parts[1] == "BgColor" || parts[1] == "WindowRadius" || parts[1] == "PanelRadius")
            {
                try { RmtWindowFrame.Sync(win); } catch { }
            }
            // Force-apply ScrollBarWidth to all ScrollBar elements in the visual tree
            if (parts[1] == "ScrollBarWidth" && win.Resources[parts[1]] is double)
            {
                double sz = (double)win.Resources[parts[1]];
                WalkVisualTree(win, (obj) =>
                {
                    if (obj is ScrollBar)
                    {
                        ScrollBar sb = (ScrollBar)obj;
                        if (sb.Orientation == System.Windows.Controls.Orientation.Vertical) sb.Width = sz;
                        else sb.Height = sz;
                    }
                });
            }
        }
        else
        {
            // 不依赖控件查找：AHK 可用任意控件名（推荐画布 id / Window）收起临时拖线
            if (parts.Length >= 2 && parts[1] == "HideTempConnection")
            {
                CancelConnectionDrag(connectionDragCanvas, true);
                return;
            }
            // AHK 准备重开指令菜单：短暂抑制 Closed 清线
            if (parts.Length >= 2 && parts[1] == "SuppressTempClear")
            {
                suppressTempClearOnMenuClosed = (parts.Length < 3 || parts[2] != "0");
                return;
            }
            if (!replay && parts.Length == 3 && TrackCardUpdate(parts[0], parts[1], text)) return;
            object ctrl = parts[0] == "Window" ? win : FindControlByPath(parts[0]);
            if (ctrl == null && parts[0] != "Window")
            {
                if (EnableLogging && AhkWpfEngine.VerboseBindLog)
                {
                    try { LogLine("debug", "Engine:Command", "Control not found: " + parts[0]); } catch { }
                }
            }
            if (ctrl != null)
            {
                // 逻辑树拖拽全部交给引擎内跑（见 TreeDrag.cs）：AHK 侧只在松手时收一条结果，
                // 不再在鼠标事件回调里逐帧同步查询引擎。
                // value = "插入线控件名|幽灵Popup名|幽灵文本名"
                if (parts[1] == "TreeDrag")
                {
                    AttachTreeDrag(ctrl, parts.Length > 2 ? parts[2] : "");
                }
                // 外部拖入：左侧指令面板按下后调用。value = "目标树名|幽灵文本|图标路径|控件名四件套"
                else if (parts[1] == "TreeDragExternal")
                {
                    string eraw = parts.Length > 2 ? parts[2] : "";
                    string[] eseg = eraw.Split(new[] { '|' }, 4);
                    if (eseg.Length >= 1)
                        BeginExternalTreeDrag(eseg[0].Trim(),
                            eseg.Length >= 2 ? eseg[1] : "",
                            eseg.Length >= 3 ? eseg[2] : "",
                            eseg.Length >= 4 ? eseg[3] : "");
                }
                // 运行期重绑事件：value = "ctrl:event,ctrl:event,..."
                // 用于「画布原地重灌」之后——注入的新元素需要重新挂鼠标事件。
                // BindEvent 内部按 (ctrl,event) 记录并比对实例，重复调用是安全的。
                else if (parts[1] == "RebindEvents")
                {
                    _controlCache.Clear();
                    try
                    {
                        foreach (var tok in parts[2].Split(','))
                        {
                            string t = tok.Trim();
                            if (t.Length == 0) continue;
                            int ci = t.IndexOf(':');
                            if (ci <= 0 || ci >= t.Length - 1) continue;
                            BindEvent(t.Substring(0, ci), t.Substring(ci + 1));
                        }
                    }
                    catch { }
                }
                // 引擎内跟鼠标：value = "1"/"0"，由 FollowCursor.cs 逐帧贴光标，免去 AHK 逐帧同步
                else if (parts[1] == "FollowCursor")
                {
                    SetFollowCursor(ctrl as System.Windows.Shapes.Line, parts.Length > 2 ? parts[2] : "1");
                    return;
                }
                else if (parts[1] == "AddItem")
                {
                    _controlCache.Clear();
                    if (ctrl is ListBox)
                    {
                        ListBox lb = (ListBox)ctrl;
                        int prevIdx = lb.SelectedIndex;
                        lb.Items.Add(parts[2]);
                        if (prevIdx != -1)
                        {
                            lb.SelectedIndex = prevIdx;
                        }
                        else
                        {
                            lb.SelectedIndex = lb.Items.Count - 1;
                            lb.ScrollIntoView(lb.SelectedItem);
                        }
                    }
                    else if (ctrl is TreeView)
                    {
                        TreeViewItem newItem = new TreeViewItem { Header = parts[2] };
                        int openParen = parts[2].LastIndexOf('(');
                        int closeParen = parts[2].LastIndexOf(')');
                        if (openParen >= 0 && closeParen > openParen)
                        {
                            string itemName = parts[2].Substring(openParen + 1, closeParen - openParen - 1);
                            newItem.Name = itemName;
                            try { win.UnregisterName(itemName); } catch { }
                            try { win.RegisterName(itemName, newItem); } catch { }
                        }
                        ((TreeView)ctrl).Items.Add(newItem);
                    }
                    else if (ctrl is TreeViewItem)
                    {
                        TreeViewItem newItem = new TreeViewItem { Header = parts[2] };
                        int openParen = parts[2].LastIndexOf('(');
                        int closeParen = parts[2].LastIndexOf(')');
                        if (openParen >= 0 && closeParen > openParen)
                        {
                            string itemName = parts[2].Substring(openParen + 1, closeParen - openParen - 1);
                            newItem.Name = itemName;
                            try { win.UnregisterName(itemName); } catch { }
                            try { win.RegisterName(itemName, newItem); } catch { }
                        }
                        ((TreeViewItem)ctrl).Items.Add(newItem);
                    }
                    else if (ctrl is ItemsControl)
                    {
                        ((ItemsControl)ctrl).Items.Add(parts[2]);
                    }
                }
                else if (parts[1] == "AdaptiveColumns")
                {
                    // 容器按自身宽度决定列数：最小列宽|间距|最多列数|内容上限
                    double slot = 300, gap = 18, maxW = 0;
                    int cap = 2;
                    if (parts.Length > 2) double.TryParse(parts[2], System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture, out slot);
                    if (parts.Length > 3) double.TryParse(parts[3], System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture, out gap);
                    if (parts.Length > 4) int.TryParse(parts[4], out cap);
                    if (parts.Length > 5) double.TryParse(parts[5], System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture, out maxW);
                    ApplyAdaptiveColumns(ctrl as Grid, slot, gap, cap, maxW);
                }
                else if (parts[1] == "AdaptiveUniform")
                {
                    // UniformGrid 按宽度决定列数：<每格最小宽度>|<最多列数>
                    double cellMin = 200;
                    int maxCols = 3;
                    if (parts.Length > 2) double.TryParse(parts[2], System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture, out cellMin);
                    if (parts.Length > 3) int.TryParse(parts[3], out maxCols);
                    ApplyAdaptiveUniform(ctrl as UniformGrid, cellMin, maxCols);
                }
                else if (parts[1] == "FlowLayout")
                {
                    // 容器按自身宽度分行（槽位像素由 AHK 指定），宽度变化由引擎内部重排
                    double slot = 124;
                    if (parts.Length > 2)
                        double.TryParse(parts[2], System.Globalization.NumberStyles.Float,
                            System.Globalization.CultureInfo.InvariantCulture, out slot);
                    ApplyFlowLayout(ctrl as Panel, slot);
                }
                else if (parts[1] == "SearchItems" && ctrl is ComboBox && parts.Length > 2)
                {
                    SearchCombo.SetItems((ComboBox)ctrl, parts[2]);
                }
                else if (parts[1] == "MacroCommands" && ctrl is MenuItem)
                {
                    SetMacroCommands((MenuItem)ctrl, parts[2]);
                }
                else if (parts[1].StartsWith("TL_", StringComparison.Ordinal) && ctrl is Border && parts.Length > 2)
                {
                    TimelineHost.Dispatch((Border)ctrl, parts[1], parts[2], RequestTimelineIcon,
                        value => SendToAhkAsync("EVENT|" + winId + "|MacroTimeline|TimelinePick|" + BridgeUtil.LengthPrefix(value)));
                    var timeline=((Border)ctrl).Child as TimelineHost;
                    if(timeline!=null && parts[1]=="TL_RESET")
                        timeline.TreeAt=point=>TimelineTreeHit(timeline.Canvas,point);
                }
                else if (parts[1] == "MacroPreview" && ctrl is ListBox)
                {
                    SetMacroPreview((ListBox)ctrl, parts[2]);
                }
                else if (parts[1] == "MacroRowAssets" && ctrl is ListBox && parts[0] == "MacroTree")
                {
                    var assets = parts[2].Replace("&amp;", "&").Split('|');
                    rowFont = new System.Windows.Media.FontFamily(assets[0]);
                    rowIcons.Clear();
                    for (int i = 1; i + 1 < assets.Length; i += 2) rowIcons[assets[i]] = assets[i + 1];
                }
                else if (parts[1] == "MacroRowSeries" && ctrl is ListBox && parts[0] == "MacroTree")
                {
                    _controlCache.Clear();
                    LoadMacroSeries((ListBox)ctrl, parts[2]);
                }
                else if (parts[1] == "JumpLinks" && ctrl is CardBorder && parts[0] == "JumpArrowCanvas")
                    MacroJumpLayer.SetLinks((CardBorder)ctrl, win, parts.Length > 2 ? parts[2] : "");
                else if (parts[1] == "BeginMacroRows" && ctrl is ListBox && parts[0] == "MacroTree")
                {
                    pendingMacroRows = new MacroRows(this, (ListBox)ctrl);
                }
                else if (parts[1] == "EndMacroRows" && ctrl is ListBox && parts[0] == "MacroTree")
                {
                    var rows = pendingMacroRows;
                    pendingMacroRows = null;
                    if (rows != null) ((ListBox)ctrl).ItemsSource = rows;
                }
                else if (parts[1] == "MacroRows" && ctrl is ListBox && parts[0] == "MacroTree")
                {
                    _controlCache.Clear();
                    var templates = new System.Collections.Generic.List<string>();
                    foreach (string record in parts[2].Split((char)30))
                    {
                        int cut = record.IndexOf('|');
                        if (cut < 1) throw new FormatException("Invalid macro row id");
                        string id = record.Substring(0, cut), payload = record.Substring(cut + 1);
                        int template;
                        if (int.TryParse(payload, out template))
                            payload = templates[template - 1];
                        else
                        {
                            payload = payload.Replace("&amp;", "&");
                            templates.Add(payload);
                        }
                        QueueCard((ListBox)ctrl, id, new[] { id }, payload, -1);
                    }
                }
                else if (parts[1] == "MacroRow" && ctrl is ListBox && parts[0] == "MacroTree")
                {
                    string[] row = parts[2].Split(new[] { '|' }, 3);
                    int index;
                    if (row.Length != 3 || !int.TryParse(row[0], out index)) return;
                    _controlCache.Clear();
                    QueueCard((ListBox)ctrl, row[1], new[] { row[1] }, row[2].Replace("&amp;", "&"), index);
                }
                else if (parts[1] == "Spotlight" && ctrl == win)
                    SetSpotlight(parts.Length > 2 ? parts[2] : "");
                else if (parts[1] == "AddXamlItem")
                {
                    _controlCache.Clear();
                    try
                    {
                        if (DeferCard(ctrl as ListBox, parts[2])) return;
                        object element = XamlReader.Parse(parts[2]);
                        // Settled chat parts replace their live tail. Drop the old named TextBox
                        // before registering the replacement so long streams do not retain old editors.
                        var chatPart = ctrl as System.Windows.Controls.Border;
                        if (chatPart != null && parts[0].StartsWith("AiStream_", StringComparison.Ordinal) && chatPart.Child != null)
                            UnregisterNamesRecursive(chatPart.Child);

                        RegisterAddedNames(element);

                        if (ctrl is ItemsControl)
                        {
                            MutableItems((ItemsControl)ctrl).Add(element);
                        }
                        else if (ctrl is System.Windows.Controls.Panel)
                        {
                            ((System.Windows.Controls.Panel)ctrl).Children.Add((UIElement)element);
                        }
                        else if (ctrl is System.Windows.Controls.Border)
                        {
                            ((System.Windows.Controls.Border)ctrl).Child = (UIElement)element;
                        }
                        else if (ctrl is ContentControl)
                        {
                            ((ContentControl)ctrl).Content = element;
                        }
                        // 注入的子树按当前界面缩放档位补一次（界面缩放只走遍历这一个通道）。
                        var addedElement = element as FrameworkElement;
                        if (addedElement != null) ApplyUiMetricsTo(addedElement);
                    }
                    catch (Exception ex)
                    {
                        try
                        {
                            LogLine("error", "Engine:Command", "XamlParse Error in AddXamlItem: " + ex.ToString());
                        }
                        catch { }
                        Console.WriteLine("XamlParse Error: " + ex.Message);
                    }
                }
                else if (parts[1] == "InsertXamlItem" && ctrl is ItemsControl)
                {
                    // 在指定索引插入卡片 XAML（value = "<index>|<xaml>"），用于逻辑树增量增删
                    _controlCache.Clear();
                    try
                    {
                        string[] idxXaml = parts[2].Split(new[] { '|' }, 2);
                        int insertIdx;
                        if (idxXaml.Length == 2 && int.TryParse(idxXaml[0], out insertIdx))
                        {
                            if (DeferCard(ctrl as ListBox, idxXaml[1], Math.Max(0, insertIdx))) return;
                            object element = XamlReader.Parse(idxXaml[1]);
                            var visited = new System.Collections.Generic.HashSet<object>();
                            Action<object> regNames = null;
                            regNames = new Action<object>((object obj) =>
                            {
                                if (obj == null || !visited.Add(obj)) return;
                                CompleteMacroCard(obj);
                                var fe = obj as FrameworkElement;
                                if (fe != null && !string.IsNullOrEmpty(fe.Name))
                                {
                                    try
                                    {
                                        var ns = NameScope.GetNameScope(win);
                                        if (ns != null) { try { ns.UnregisterName(fe.Name); } catch { } ns.RegisterName(fe.Name, fe); }
                                        else { try { win.UnregisterName(fe.Name); } catch { } win.RegisterName(fe.Name, fe); }
                                    }
                                    catch { }
                                }
                                var dobj = obj as DependencyObject;
                                if (dobj != null)
                                {
                                    foreach (object child in System.Windows.LogicalTreeHelper.GetChildren(dobj)) regNames(child);
                                    var cc = dobj as System.Windows.Controls.ContentControl;
                                    if (cc != null && cc.Content != null) regNames(cc.Content);
                                    var dec = dobj as System.Windows.Controls.Decorator;
                                    if (dec != null && dec.Child != null) regNames(dec.Child);
                                    var panel = dobj as System.Windows.Controls.Panel;
                                    if (panel != null) { foreach (UIElement c in panel.Children) regNames(c); }
                                    var ic = dobj as ItemsControl;
                                    if (ic != null) { foreach (object item in ic.Items) regNames(item); }
                                }
                            });
                            regNames(element);
                            if (insertIdx < 0) insertIdx = 0;
                            if (insertIdx > ((ItemsControl)ctrl).Items.Count) insertIdx = ((ItemsControl)ctrl).Items.Count;
                            if (insertIdx == 0 && parts[0].StartsWith("SideAiMsgs_", StringComparison.Ordinal))
                                AnchorOlderChatRow((ItemsControl)ctrl, element as FrameworkElement);
                            MutableItems((ItemsControl)ctrl).Insert(insertIdx, element);
                            // 与 AddXamlItem 一致：插入的子树按当前档位补一次缩放。
                            var insertedElement = element as FrameworkElement;
                            if (insertedElement != null) ApplyUiMetricsTo(insertedElement);
                        }
                    }
                    catch (Exception ex)
                    {
                        try { LogLine("error", "Engine:Command", "XamlParse Error in InsertXamlItem: " + ex.ToString()); } catch { }
                        Console.WriteLine("XamlParse Error: " + ex.Message);
                    }
                }
                else if (parts[1] == "SelectByTag" && ctrl is TreeView)
                {
                    string tagHash = parts[2];
                    Func<ItemsControl, TreeViewItem> findAndExpand = null;
                    findAndExpand = (parent) =>
                    {
                        foreach (object item in parent.Items)
                        {
                            TreeViewItem tvi = item as TreeViewItem;
                            if (tvi != null)
                            {
                                if (tvi.Tag != null && tvi.Tag.ToString() == tagHash)
                                {
                                    return tvi;
                                }
                                TreeViewItem found = findAndExpand(tvi);
                                if (found != null)
                                {
                                    tvi.IsExpanded = true;
                                    return found;
                                }
                            }
                        }
                        return null;
                    };

                    TreeViewItem result = findAndExpand((TreeView)ctrl);
                    if (result != null)
                    {
                        result.IsSelected = true;
                        result.BringIntoView();
                    }
                }
                else if (parts[1] == "SelectByTag" && ctrl is ListBox)
                {
                    // 逻辑树卡片：按 Tag 找到卡片并滚到可见（不设 SelectedItem，选中视觉由勾选标记承担）
                    string tagHash = parts[2];
                    EnsureCard("CardBd_" + tagHash);
                    if (tagHash.StartsWith("n", StringComparison.Ordinal) &&
                        RevealMacroCard(win.FindName("CardBd_" + tagHash) as FrameworkElement, (ListBox)ctrl))
                        return;
                    foreach (object item in ((ListBox)ctrl).Items)
                    {
                        var lbi = item as ListBoxItem;
                        if (lbi == null)
                            continue;
                        bool match = (lbi.Tag != null && lbi.Tag.ToString() == tagHash);
                        if (!match)
                            match = FindDescendantByTag(lbi, tagHash) != null;
                        if (match)
                        {
                            ((ListBox)ctrl).ScrollIntoView(lbi);
                            break;
                        }
                    }
                }
                else if (parts[1] == "Document" && ctrl is RichTextBox)
                {
                    try
                    {
                        FlowDocument doc = (FlowDocument)XamlReader.Parse(parts[2]);
                        ((RichTextBox)ctrl).Document = doc;
                    }
                    catch (Exception ex)
                    {
                        if (EnableLogging)
                        {
                            try { LogLine("error", "Engine:Command", "Parse Error: " + ex.Message + "\n" + (ex.InnerException != null ? ex.InnerException.Message : "") + "\nString: " + TruncateForLog(parts[2], 2000)); } catch { }
                        }
                    }
                }
                else if (parts[1] == "Background")
                {
                    if (ctrl is System.Windows.Controls.Control)
                    {
                        if (parts[2].StartsWith("{DynamicResource ") && parts[2].EndsWith("}")) ((System.Windows.Controls.Control)ctrl).SetResourceReference(System.Windows.Controls.Control.BackgroundProperty, parts[2].Substring(17, parts[2].Length - 18));
                        else ((System.Windows.Controls.Control)ctrl).Background = new System.Windows.Media.BrushConverter().ConvertFromString(parts[2]) as System.Windows.Media.Brush;
                    }
                    else if (ctrl is System.Windows.Controls.Border)
                    {
                        if (parts[2].StartsWith("{DynamicResource ") && parts[2].EndsWith("}")) ((System.Windows.Controls.Border)ctrl).SetResourceReference(System.Windows.Controls.Border.BackgroundProperty, parts[2].Substring(17, parts[2].Length - 18));
                        else ((System.Windows.Controls.Border)ctrl).Background = new System.Windows.Media.BrushConverter().ConvertFromString(parts[2]) as System.Windows.Media.Brush;
                    }
                    else if (ctrl is System.Windows.Controls.Panel)
                    {
                        if (parts[2].StartsWith("{DynamicResource ") && parts[2].EndsWith("}")) ((System.Windows.Controls.Panel)ctrl).SetResourceReference(System.Windows.Controls.Panel.BackgroundProperty, parts[2].Substring(17, parts[2].Length - 18));
                        else ((System.Windows.Controls.Panel)ctrl).Background = new System.Windows.Media.BrushConverter().ConvertFromString(parts[2]) as System.Windows.Media.Brush;
                    }
                }
                else if (parts[1] == "Foreground")
                {
                    if (ctrl is System.Windows.Controls.Control)
                    {
                        if (parts[2].StartsWith("{DynamicResource ") && parts[2].EndsWith("}")) ((System.Windows.Controls.Control)ctrl).SetResourceReference(System.Windows.Controls.Control.ForegroundProperty, parts[2].Substring(17, parts[2].Length - 18));
                        else ((System.Windows.Controls.Control)ctrl).Foreground = new System.Windows.Media.BrushConverter().ConvertFromString(parts[2]) as System.Windows.Media.Brush;
                    }
                    else if (ctrl is TextBlock)
                    {
                        if (parts[2].StartsWith("{DynamicResource ") && parts[2].EndsWith("}")) ((TextBlock)ctrl).SetResourceReference(TextBlock.ForegroundProperty, parts[2].Substring(17, parts[2].Length - 18));
                        else ((TextBlock)ctrl).Foreground = new System.Windows.Media.BrushConverter().ConvertFromString(parts[2]) as System.Windows.Media.Brush;
                    }
                    else if (ctrl is TextElement)
                    {
                        if (parts[2].StartsWith("{DynamicResource ") && parts[2].EndsWith("}")) ((TextElement)ctrl).SetResourceReference(TextElement.ForegroundProperty, parts[2].Substring(17, parts[2].Length - 18));
                        else ((TextElement)ctrl).Foreground = new System.Windows.Media.BrushConverter().ConvertFromString(parts[2]) as System.Windows.Media.Brush;
                    }
                }
                else if (parts[1] == "BorderBrush")
                {
                    if (ctrl is System.Windows.Controls.Border)
                    {
                        if (parts[2].StartsWith("{DynamicResource ") && parts[2].EndsWith("}")) ((System.Windows.Controls.Border)ctrl).SetResourceReference(System.Windows.Controls.Border.BorderBrushProperty, parts[2].Substring(17, parts[2].Length - 18));
                        else ((System.Windows.Controls.Border)ctrl).BorderBrush = new System.Windows.Media.BrushConverter().ConvertFromString(parts[2]) as System.Windows.Media.Brush;
                    }
                    else if (ctrl is System.Windows.Controls.Control)
                    {
                        if (parts[2].StartsWith("{DynamicResource ") && parts[2].EndsWith("}")) ((System.Windows.Controls.Control)ctrl).SetResourceReference(System.Windows.Controls.Control.BorderBrushProperty, parts[2].Substring(17, parts[2].Length - 18));
                        else ((System.Windows.Controls.Control)ctrl).BorderBrush = new System.Windows.Media.BrushConverter().ConvertFromString(parts[2]) as System.Windows.Media.Brush;
                    }
                }
                else if (parts[1] == "Stroke" && ctrl is System.Windows.Shapes.Shape)
                {
                    if (parts[2].StartsWith("{DynamicResource ") && parts[2].EndsWith("}")) ((System.Windows.Shapes.Shape)ctrl).SetResourceReference(System.Windows.Shapes.Shape.StrokeProperty, parts[2].Substring(17, parts[2].Length - 18));
                    else ((System.Windows.Shapes.Shape)ctrl).Stroke = new System.Windows.Media.BrushConverter().ConvertFromString(parts[2]) as System.Windows.Media.Brush;
                }
                else if (parts[1] == "Fill" && ctrl is System.Windows.Shapes.Shape)
                {
                    if (parts[2].StartsWith("{DynamicResource ") && parts[2].EndsWith("}")) ((System.Windows.Shapes.Shape)ctrl).SetResourceReference(System.Windows.Shapes.Shape.FillProperty, parts[2].Substring(17, parts[2].Length - 18));
                    else ((System.Windows.Shapes.Shape)ctrl).Fill = new System.Windows.Media.BrushConverter().ConvertFromString(parts[2]) as System.Windows.Media.Brush;
                }
                else if (parts[1] == "StrokeThickness" && ctrl is System.Windows.Shapes.Shape)
                {
                    ((System.Windows.Shapes.Shape)ctrl).StrokeThickness = double.Parse(parts[2], System.Globalization.CultureInfo.InvariantCulture);
                }
                else if (parts[1] == "RemoveItem" && ctrl is ItemsControl)
                {
                    _controlCache.Clear();
                    var itemsControl = (ItemsControl)ctrl;
                    object toRemove = null;
                    foreach (var item in itemsControl.Items)
                    {
                        bool match = item.ToString() == parts[2];
                        if (!match && item is System.Windows.Controls.ListBoxItem)
                        {
                            var lbi = (System.Windows.Controls.ListBoxItem)item;
                            match = (lbi.Content != null && lbi.Content.ToString() == parts[2]);
                        }
                        if (!match && item is FrameworkElement)
                        {
                            var fe = (FrameworkElement)item;
                            match = (fe.Tag != null && fe.Tag.ToString() == parts[2]);
                        }
                        if (match)
                        {
                            toRemove = item;
                            break;
                        }
                    }
                    if (toRemove != null)
                    {
                        var retired = MacroRowProviders.Capture(itemsControl, toRemove);
                        if (toRemove is DeferredCard) ForgetCard((DeferredCard)toRemove);
                        else if (toRemove is DependencyObject)
                        {
                            try { UnregisterNamesRecursive((DependencyObject)toRemove); } catch { }
                        }
                        try
                        {
                            MutableItems(itemsControl).Remove(toRemove);
                            MacroRowProviders.Retire(itemsControl, retired);
                        }
                        catch { }
                    }
                }
                else if (parts[1] == "ClearItems")
                {
                    _controlCache.Clear();
                    if (ctrl is ItemsControl)
                    {
                        var ic = (ItemsControl)ctrl;
                        var retired = MacroRowProviders.Capture(ic);
                        var itemsList = new System.Collections.Generic.List<object>();
                        try
                        {
                            if (ic.Name == "MacroTree" && pendingMacroRows != null)
                            {
                                pendingMacroRows = null;
                                itemsList.AddRange(cardsById.Values.Distinct());
                            }
                            if (ic.ItemsSource is MacroRows) {
                                initialMacroRows = null;
                                itemsList.AddRange(cardsById.Values.Distinct());
                            } else foreach (var item in ic.Items) itemsList.Add(item);
                        }
                        catch { }
                        foreach (var item in itemsList)
                        {
                            if (item is DeferredCard) ForgetCard((DeferredCard)item);
                            else if (item is DependencyObject)
                            {
                                try { UnregisterNamesRecursive((DependencyObject)item); } catch { }
                            }
                        }
                        if (ic.ItemsSource is MacroRows) ic.ItemsSource = null;
                        else try { ic.Items.Clear(); } catch { }
                        if (ic.Items.Count == 0) MacroRowProviders.Retire(ic, retired);
                    }
                    else if (ctrl is System.Windows.Controls.Panel)
                    {
                        var panel = (System.Windows.Controls.Panel)ctrl;
                        var childrenList = new System.Collections.Generic.List<UIElement>();
                        try
                        {
                            foreach (UIElement child in panel.Children) childrenList.Add(child);
                        }
                        catch { }
                        foreach (var child in childrenList)
                        {
                            if (child is DependencyObject)
                            {
                                try { UnregisterNamesRecursive((DependencyObject)child); } catch { }
                            }
                        }
                        try { panel.Children.Clear(); } catch { }
                    }
                    else if (ctrl is System.Windows.Controls.Border)
                    {
                        var border = (System.Windows.Controls.Border)ctrl;
                        if (border.Child != null)
                        {
                            try { UnregisterNamesRecursive(border.Child); } catch { }
                        }
                        try { border.Child = null; } catch { }
                    }
                    else if (ctrl is ContentControl)
                    {
                        var cc = (ContentControl)ctrl;
                        if (cc.Content is DependencyObject)
                        {
                            try { UnregisterNamesRecursive((DependencyObject)cc.Content); } catch { }
                        }
                        try { cc.Content = null; } catch { }
                    }
                }
                else if (parts[1] == "Play" && ctrl is MediaElement)
                {
                    ((MediaElement)ctrl).Play();
                }
                else if (parts[1] == "Pause" && ctrl is MediaElement)
                {
                    ((MediaElement)ctrl).Pause();
                }
                else if (parts[1] == "Stop" && ctrl is MediaElement)
                {
                    ((MediaElement)ctrl).Stop();
                }
                else if (parts[1] == "Seek" && ctrl is MediaElement)
                {
                    double secs;
                    if (double.TryParse(parts[2], out secs))
                    {
                        ((MediaElement)ctrl).Position = TimeSpan.FromSeconds(secs);
                    }
                }
                else if (parts[1] == "NavigateToString" && ctrl is System.Windows.Controls.WebBrowser)
                {
                    try
                    {
                        byte[] htmlBytes = Convert.FromBase64String(parts[2]);
                        string html = Encoding.UTF8.GetString(htmlBytes);
                        ((System.Windows.Controls.WebBrowser)ctrl).NavigateToString(html);
                    }
                    catch (Exception ex)
                    {
                        Console.WriteLine("NavigateToString error: " + ex.Message);
                    }
                }
                // 宽度动画：在引擎侧用 DoubleAnimation 跑，AHK 只发一条命令。
                // 展开/收起侧栏原先靠 AHK 16ms 定时器每帧给每个页签发 Width，一帧几十条
                // 同步 SendMessage；改到这里后整段动画只有一条 IPC，且由 WPF 按合成帧驱动。
                // value = "目标[,时长ms[,起始]]"，时长 0（或负数）表示立即落定（也会清掉残留动画）。
                else if (parts[1] == "AnimWidth")
                {
                    var fe = ctrl as FrameworkElement;
                    if (fe != null)
                    {
                        string raw = parts.Length > 2 ? parts[2] : "";
                        string[] av = raw.Split(',');
                        double toW;
                        if (av.Length >= 1 && double.TryParse(av[0].Trim(), System.Globalization.NumberStyles.Float,
                                System.Globalization.CultureInfo.InvariantCulture, out toW))
                        {
                            int durMs = 220;
                            if (av.Length >= 2 && av[1].Trim().Length > 0)
                                int.TryParse(av[1].Trim(), out durMs);
                            double fromW = 0;
                            bool hasFrom = av.Length >= 3 && double.TryParse(av[2].Trim(),
                                System.Globalization.NumberStyles.Float,
                                System.Globalization.CultureInfo.InvariantCulture, out fromW);

                            if (durMs <= 0)
                            {
                                // 落定：先摘掉动画，否则本地值会被动画优先级遮蔽
                                fe.BeginAnimation(FrameworkElement.WidthProperty, null);
                                fe.Width = toW;
                            }
                            else
                            {
                                var dur = new Duration(TimeSpan.FromMilliseconds(durMs));
                                var anim = hasFrom
                                    ? new System.Windows.Media.Animation.DoubleAnimation(fromW, toW, dur)
                                    : new System.Windows.Media.Animation.DoubleAnimation(toW, dur);
                                anim.EasingFunction = new System.Windows.Media.Animation.CubicEase
                                {
                                    EasingMode = System.Windows.Media.Animation.EasingMode.EaseOut
                                };
                                anim.FillBehavior = System.Windows.Media.Animation.FillBehavior.HoldEnd;
                                anim.Completed += (s2, e2) =>
                                {
                                    // 动画结束后把值写成基准值，后续普通 Width 命令才生效
                                    try
                                    {
                                        fe.BeginAnimation(FrameworkElement.WidthProperty, null);
                                        fe.Width = toW;
                                    }
                                    catch { }
                                };
                                fe.BeginAnimation(FrameworkElement.WidthProperty, anim);
                            }
                        }
                    }
                }
                else if (parts[1] == "BindEvent")
                {
                    BindEvent(parts[0], parts[2]);
                }
                // Epic5 虚拟列表命令（只加不改既有契约；ListBox 守卫，实现见文件尾 VirtualListHost 类）
                else if (parts[1].StartsWith("VL_") && ctrl is ListBox)
                {
                    VirtualListHost.Dispatch(win, winId, (ListBox)ctrl, parts[1], parts[2], t => SendToAhk(t), RequestIconSource, ApplyUiMetricsTo);
                }
                // 取色器（Picker）：预览渲染在 daemon 进程内本地驱动，零 IPC（确认时 AHK 本地读坐标+颜色）
                // parts[2] = "GridN|CellSize"（DIP），缺省 9|12
                else if (parts[1] == "PickerStart" && ctrl is Window)
                {
                    StartPicker(winId, (Window)ctrl, parts.Length >= 3 ? parts[2] : "");
                }
                else if (parts[1] == "PickerStop" && ctrl is Window)
                {
                    StopPicker(winId);
                }
#if ENABLE_WEBVIEW
                else if (parts[1] == "Navigate" && ctrl is Microsoft.Web.WebView2.Wpf.WebView2) {
                    try {
                        ((Microsoft.Web.WebView2.Wpf.WebView2)ctrl).CoreWebView2.Navigate(parts[2]);
                    } catch { }
                } else if (parts[1] == "ExecuteScript" && ctrl is Microsoft.Web.WebView2.Wpf.WebView2) {
                    try {
                        ((Microsoft.Web.WebView2.Wpf.WebView2)ctrl).CoreWebView2.ExecuteScriptAsync(Encoding.UTF8.GetString(Convert.FromBase64String(parts[2])));
                    } catch { }
                } else if (parts[1] == "PostWebMessage" && ctrl is Microsoft.Web.WebView2.Wpf.WebView2) {
                    try {
                        ((Microsoft.Web.WebView2.Wpf.WebView2)ctrl).CoreWebView2.PostWebMessageAsString(parts[2]);
                    } catch { }
                } else if (parts[1] == "GoBack" && ctrl is Microsoft.Web.WebView2.Wpf.WebView2) {
                    try { ((Microsoft.Web.WebView2.Wpf.WebView2)ctrl).GoBack(); } catch { }
                } else if (parts[1] == "GoForward" && ctrl is Microsoft.Web.WebView2.Wpf.WebView2) {
                    try { ((Microsoft.Web.WebView2.Wpf.WebView2)ctrl).GoForward(); } catch { }
                } else if (parts[1] == "Refresh" && ctrl is Microsoft.Web.WebView2.Wpf.WebView2) {
                    try { ((Microsoft.Web.WebView2.Wpf.WebView2)ctrl).Reload(); } catch { }
                } else if (parts[1] == "OpenDevTools" && ctrl is Microsoft.Web.WebView2.Wpf.WebView2) {
                    try { ((Microsoft.Web.WebView2.Wpf.WebView2)ctrl).CoreWebView2.OpenDevToolsWindow(); } catch { }
                }
#endif
#if ENABLE_AVALONEDIT
                else if (ctrl is ContentControl && parts[1].StartsWith("AE_")) {
                    // AvalonEdit commands — the ContentControl hosts the TextEditor
                    var host = ctrl as ContentControl;
                    var editor = host != null ? host.Content as TextEditor : null;
                    if (editor == null) {
                        // First-time init: create AvalonEdit inside the ContentControl
                        if (parts[1] == "AE_Init") {
                            editor = new TextEditor();
                            editor.FontFamily = new System.Windows.Media.FontFamily("Consolas");
                            editor.FontSize = 14;
                            editor.ShowLineNumbers = true;
                            editor.WordWrap = false;
                            editor.HorizontalScrollBarVisibility = ScrollBarVisibility.Auto;
                            editor.VerticalScrollBarVisibility = ScrollBarVisibility.Auto;
                            editor.Options.EnableHyperlinks = false;
                            editor.Options.EnableEmailHyperlinks = false;
                            editor.Options.ShowEndOfLine = false;
                            editor.Options.ShowSpaces = false;
                            editor.Options.ShowTabs = false;
                            editor.Options.HighlightCurrentLine = true;
                            editor.Options.AllowScrollBelowDocument = true;
                            editor.Options.ConvertTabsToSpaces = true;
                            editor.Options.IndentationSize = 4;
                            // Install search panel
                            SearchPanel.Install(editor);
                            // Wire events
                            string eName = ((FrameworkElement)host).Name;
                            editor.TextChanged += (s, e2) => {
                                SendToAhk("EVENT|" + winId + "|" + eName + "|TextChanged|" + BridgeUtil.LengthPrefix(editor.Document.LineCount.ToString()) + "\n");
                            };
                            editor.TextArea.Caret.PositionChanged += (s, e2) => {
                                int line = editor.TextArea.Caret.Line;
                                int col = editor.TextArea.Caret.Column;
                                int offset = editor.TextArea.Caret.Offset;
                                SendToAhk("EVENT|" + winId + "|" + eName + "|CaretChanged|" + BridgeUtil.LengthPrefix(line + "," + col + "," + offset) + "\n");
                            };
                            ((ContentControl)host).Content = editor;
                            // Apply initial theme from parts[2] if provided
                            if (parts.Length > 2 && !string.IsNullOrEmpty(parts[2])) {
                                ApplyAvalonEditTheme(editor, parts[2]);
                            }
                        }
                    }
                    if (editor != null) {
                        string aeCmd = parts[1].Substring(3); // strip "AE_"
                        string aeVal = parts.Length > 2 ? parts[2] : "";
                        switch (aeCmd) {
                            case "Init": break; // Already handled above
                            case "SetText":
                                try {
                                    string decoded = Encoding.UTF8.GetString(Convert.FromBase64String(aeVal));
                                    editor.Document.Text = decoded;
                                } catch {
                                    editor.Document.Text = aeVal;
                                }
                                break;
                            case "GetText": {
                                string b64 = Convert.ToBase64String(Encoding.UTF8.GetBytes(editor.Document.Text));
                                SendToAhk("EVENT|" + winId + "|" + ((FrameworkElement)host).Name + "|TextContent|" + BridgeUtil.LengthPrefix(b64) + "\n");
                                break;
                            }
                            case "AppendText":
                                try {
                                    string decoded = Encoding.UTF8.GetString(Convert.FromBase64String(aeVal));
                                    editor.AppendText(decoded);
                                } catch {
                                    editor.AppendText(aeVal);
                                }
                                break;
                            case "SetLanguage":
                                try {
                                    var hlDef = HighlightingManager.Instance.GetDefinition(aeVal);
                                    if (hlDef == null) {
                                        // Try common aliases
                                        switch (aeVal.ToLower()) {
                                            case "ahk": case "autohotkey": hlDef = HighlightingManager.Instance.GetDefinition("Python"); break; // Closest built-in
                                            case "cs": case "csharp": hlDef = HighlightingManager.Instance.GetDefinition("C#"); break;
                                            case "js": case "javascript": hlDef = HighlightingManager.Instance.GetDefinition("JavaScript"); break;
                                            case "py": case "python": hlDef = HighlightingManager.Instance.GetDefinition("Python"); break;
                                            case "xml": case "xaml": hlDef = HighlightingManager.Instance.GetDefinition("XML"); break;
                                            case "html": hlDef = HighlightingManager.Instance.GetDefinition("HTML"); break;
                                            case "css": hlDef = HighlightingManager.Instance.GetDefinition("CSS"); break;
                                            case "json": hlDef = HighlightingManager.Instance.GetDefinition("JavaScript"); break;
                                            case "sql": hlDef = HighlightingManager.Instance.GetDefinition("TSQL"); break;
                                            case "md": case "markdown": hlDef = HighlightingManager.Instance.GetDefinition("MarkDown"); break;
                                            case "cpp": case "c++": case "c": hlDef = HighlightingManager.Instance.GetDefinition("C++"); break;
                                            case "java": hlDef = HighlightingManager.Instance.GetDefinition("Java"); break;
                                            case "ps": case "powershell": hlDef = HighlightingManager.Instance.GetDefinition("PowerShell"); break;
                                            case "bat": case "batch": case "cmd": hlDef = HighlightingManager.Instance.GetDefinition("BAT"); break;
                                            case "vb": case "vbnet": hlDef = HighlightingManager.Instance.GetDefinition("VB"); break;
                                            case "php": hlDef = HighlightingManager.Instance.GetDefinition("PHP"); break;
                                        }
                                    }
                                    editor.SyntaxHighlighting = hlDef;
                                } catch { }
                                break;
                            case "SetTheme":
                                ApplyAvalonEditTheme(editor, aeVal);
                                break;
                            case "ShowLineNumbers":
                                editor.ShowLineNumbers = aeVal != "0" && aeVal.ToLower() != "false";
                                break;
                            case "WordWrap":
                                editor.WordWrap = aeVal != "0" && aeVal.ToLower() != "false";
                                break;
                            case "ReadOnly":
                                editor.IsReadOnly = aeVal != "0" && aeVal.ToLower() != "false";
                                break;
                            case "FontSize":
                                double fs; if (double.TryParse(aeVal, out fs)) editor.FontSize = fs;
                                break;
                            case "FontFamily":
                                editor.FontFamily = new System.Windows.Media.FontFamily(aeVal);
                                break;
                            case "TabSize":
                                int ts; if (int.TryParse(aeVal, out ts)) editor.Options.IndentationSize = ts;
                                break;
                            case "GotoLine": {
                                int ln; if (int.TryParse(aeVal, out ln) && ln > 0 && ln <= editor.Document.LineCount) {
                                    editor.ScrollToLine(ln);
                                    editor.TextArea.Caret.Line = ln;
                                    editor.TextArea.Caret.Column = 1;
                                }
                                break;
                            }
                            case "GotoOffset": {
                                int off; if (int.TryParse(aeVal, out off)) {
                                    if (off >= 0 && off <= editor.Document.TextLength) {
                                        editor.CaretOffset = off;
                                        editor.ScrollTo(editor.TextArea.Caret.Line, editor.TextArea.Caret.Column);
                                    }
                                }
                                break;
                            }
                            case "Select": {
                                string[] sel = aeVal.Split(',');
                                if (sel.Length >= 2) {
                                    int start, len;
                                    if (int.TryParse(sel[0], out start) && int.TryParse(sel[1], out len)) {
                                        if (start >= 0 && start + len <= editor.Document.TextLength) {
                                            editor.Select(start, len);
                                            editor.ScrollTo(editor.TextArea.Caret.Line, editor.TextArea.Caret.Column);
                                        }
                                    }
                                }
                                break;
                            }
                            case "InsertText": {
                                try {
                                    string decoded = Encoding.UTF8.GetString(Convert.FromBase64String(aeVal));
                                    editor.Document.Insert(editor.CaretOffset, decoded);
                                } catch {
                                    editor.Document.Insert(editor.CaretOffset, aeVal);
                                }
                                break;
                            }
                            case "Find": {
                                // Open built-in search panel with query
                                var sp = SearchPanel.Install(editor);
                                // The SearchPanel doesn't expose a programmatic "search for" method easily,
                                // so we use reflection or just open it
                                sp.Open();
                                if (!string.IsNullOrEmpty(aeVal)) {
                                    // Set search text via reflection
                                    try {
                                        var searchProp = sp.GetType().GetProperty("SearchPattern");
                                        if (searchProp != null) searchProp.SetValue(sp, aeVal);
                                    } catch { }
                                }
                                break;
                            }
                            case "ReplaceAll": {
                                string[] rp = aeVal.Split(new[] { "|||" }, StringSplitOptions.None);
                                if (rp.Length >= 2) {
                                    string findText = rp[0], replText = rp[1];
                                    editor.Document.Text = editor.Document.Text.Replace(findText, replText);
                                }
                                break;
                            }
                            case "HighlightLine": {
                                // Set current line highlight — AvalonEdit does this natively
                                // but we can also add a custom background marker
                                int hlLine;
                                if (int.TryParse(aeVal, out hlLine) && hlLine > 0 && hlLine <= editor.Document.LineCount) {
                                    editor.ScrollToLine(hlLine);
                                    var docLine = editor.Document.GetLineByNumber(hlLine);
                                    editor.Select(docLine.Offset, docLine.Length);
                                }
                                break;
                            }
                            case "FoldAll":
                                if (editor.Tag is FoldingManager) {
                                    var fm = (FoldingManager)editor.Tag;
                                    foreach (var fold in fm.AllFoldings) fold.IsFolded = true;
                                }
                                break;
                            case "UnfoldAll":
                                if (editor.Tag is FoldingManager) {
                                    var fm = (FoldingManager)editor.Tag;
                                    foreach (var fold in fm.AllFoldings) fold.IsFolded = false;
                                }
                                break;
                            case "SetFolding": {
                                // Initialize or update folding based on brace-matching
                                FoldingManager foldMgr = editor.Tag as FoldingManager;
                                if (foldMgr == null) {
                                    foldMgr = FoldingManager.Install(editor.TextArea);
                                    editor.Tag = foldMgr;
                                    
                                    // Replace standard boxy FoldingMargin with SexyFoldingMargin
                                    for (int i = 0; i < editor.TextArea.LeftMargins.Count; i++) {
                                        var margin = editor.TextArea.LeftMargins[i];
                                        if (margin.GetType().Name == "FoldingMargin") {
                                            editor.TextArea.LeftMargins[i] = new SexyFoldingMargin() { FoldingManager = foldMgr };
                                            break;
                                        }
                                    }
                                }
                                var strategy = new BraceFoldingStrategy();
                                strategy.UpdateFoldings(foldMgr, editor.Document);
                                
                                // Re-apply theme styling to the folding margin if current theme is stored
                                if (editor.Resources.Contains("CurrentTheme")) {
                                    ApplyAvalonEditTheme(editor, (string)editor.Resources["CurrentTheme"]);
                                }
                                break;
                            }
                            case "ShowCompletion": {
                                // Show a WPF-styled autocomplete popup with the provided items
                                try {
                                    string decoded = Encoding.UTF8.GetString(Convert.FromBase64String(aeVal));
                                    string[] items = decoded.Split(new[] { '\n' }, StringSplitOptions.RemoveEmptyEntries);
                                    var completionWindow = new CompletionWindow(editor.TextArea);
                                    
                                    // Custom visual styling matching the host/editor theme
                                    try {
                                        completionWindow.Background = editor.Background;
                                        completionWindow.BorderBrush = editor.LineNumbersForeground ?? System.Windows.Media.Brushes.Gray;
                                        completionWindow.BorderThickness = new System.Windows.Thickness(1);
                                        completionWindow.Foreground = editor.Foreground;
                                        completionWindow.FontFamily = editor.FontFamily;
                                        completionWindow.FontSize = editor.FontSize;
                                        completionWindow.MinWidth = 240;
                                        completionWindow.WindowStyle = System.Windows.WindowStyle.None;
                                        completionWindow.ResizeMode = System.Windows.ResizeMode.NoResize;
                                        
                                        var listBox = completionWindow.CompletionList.ListBox;
                                        if (listBox != null) {
                                            listBox.Background = System.Windows.Media.Brushes.Transparent;
                                            listBox.BorderThickness = new System.Windows.Thickness(0);
                                            listBox.Foreground = editor.Foreground;
                                            listBox.FontFamily = editor.FontFamily;
                                            listBox.FontSize = editor.FontSize;
                                            listBox.Padding = new System.Windows.Thickness(4);
                                            
                                            // Styled ListBoxItem container for hover/selection visual parity
                                            var itemStyle = new System.Windows.Style(typeof(System.Windows.Controls.ListBoxItem));
                                            itemStyle.Setters.Add(new System.Windows.Setter(System.Windows.Controls.ListBoxItem.BackgroundProperty, System.Windows.Media.Brushes.Transparent));
                                            itemStyle.Setters.Add(new System.Windows.Setter(System.Windows.Controls.ListBoxItem.ForegroundProperty, editor.Foreground));
                                            itemStyle.Setters.Add(new System.Windows.Setter(System.Windows.Controls.ListBoxItem.PaddingProperty, new System.Windows.Thickness(10, 5, 10, 5)));
                                            itemStyle.Setters.Add(new System.Windows.Setter(System.Windows.Controls.ListBoxItem.MarginProperty, new System.Windows.Thickness(0, 1, 0, 1)));
                                            
                                            // Selection Highlight
                                            var triggerSelected = new System.Windows.Trigger { Property = System.Windows.Controls.ListBoxItem.IsSelectedProperty, Value = true };
                                            triggerSelected.Setters.Add(new System.Windows.Setter(System.Windows.Controls.ListBoxItem.BackgroundProperty, editor.TextArea.SelectionBrush ?? System.Windows.Media.Brushes.DodgerBlue));
                                            triggerSelected.Setters.Add(new System.Windows.Setter(System.Windows.Controls.ListBoxItem.ForegroundProperty, editor.Foreground));
                                            
                                            // Hover Highlight
                                            var triggerHover = new System.Windows.Trigger { Property = System.Windows.Controls.ListBoxItem.IsMouseOverProperty, Value = true };
                                            System.Windows.Media.Brush hoverBrush = null;
                                            var selBrush = editor.TextArea.SelectionBrush as System.Windows.Media.SolidColorBrush;
                                            if (selBrush != null) {
                                                hoverBrush = new System.Windows.Media.SolidColorBrush(System.Windows.Media.Color.FromArgb(40, selBrush.Color.R, selBrush.Color.G, selBrush.Color.B));
                                            } else {
                                                hoverBrush = new System.Windows.Media.SolidColorBrush(System.Windows.Media.Color.FromArgb(20, 128, 128, 128));
                                            }
                                            triggerHover.Setters.Add(new System.Windows.Setter(System.Windows.Controls.ListBoxItem.BackgroundProperty, hoverBrush));
                                            
                                            itemStyle.Triggers.Add(triggerSelected);
                                            itemStyle.Triggers.Add(triggerHover);
                                            listBox.ItemContainerStyle = itemStyle;
                                        }
                                    } catch { }
                                    
                                    foreach (string item in items) {
                                        string[] itemParts = item.Split(new[] { '|' }, 2);
                                        string completionText = itemParts[0].Trim();
                                        string desc = itemParts.Length > 1 ? itemParts[1].Trim() : "";
                                        completionWindow.CompletionList.CompletionData.Add(
                                            new AhkCompletionData(completionText, desc));
                                    }
                                    completionWindow.Show();
                                    completionWindow.Closed += (s2, e2) => {
                                        // Notify AHK which item was selected
                                        SendToAhk("EVENT|" + winId + "|" + ((FrameworkElement)host).Name + "|CompletionClosed|\n");
                                    };
                                } catch { }
                                break;
                            }
                            case "AddMarker": {
                                // Format: line,type (error|warning|info|breakpoint)
                                // TODO: Add colored marker support with custom margin rendering
                                break;
                            }
                            case "ClearMarkers":
                                break;
                            case "HighlightCurrentLine":
                                editor.Options.HighlightCurrentLine = aeVal != "0" && aeVal.ToLower() != "false";
                                break;
                            case "ShowSpaces":
                                editor.Options.ShowSpaces = aeVal != "0" && aeVal.ToLower() != "false";
                                break;
                            case "ShowTabs":
                                editor.Options.ShowTabs = aeVal != "0" && aeVal.ToLower() != "false";
                                break;
                            case "ShowEndOfLine":
                                editor.Options.ShowEndOfLine = aeVal != "0" && aeVal.ToLower() != "false";
                                break;
                        }
                    }
                }
#endif
#if ENABLE_DOCUMENT
                else if (parts[1].StartsWith("Doc_") && ctrl is RichTextBox) {
                    var rtb = (RichTextBox)ctrl;
                    if (rtb.Tag == null || rtb.Tag.ToString() != "wired") {
                        rtb.SelectionChanged += (s, e) => {
                            var r = rtb.Selection;
                            var fw = r.GetPropertyValue(TextElement.FontWeightProperty);
                            var fs = r.GetPropertyValue(TextElement.FontStyleProperty);
                            var td = r.GetPropertyValue(Inline.TextDecorationsProperty);
                            var sz = r.GetPropertyValue(TextElement.FontSizeProperty);
                            var ff = r.GetPropertyValue(TextElement.FontFamilyProperty);
                            
                            string b = (fw != DependencyProperty.UnsetValue && (FontWeight)fw >= FontWeights.SemiBold) ? "1" : "0";
                            string i = (fs != DependencyProperty.UnsetValue && (FontStyle)fs == FontStyles.Italic) ? "1" : "0";
                            string u = (td != DependencyProperty.UnsetValue && td == TextDecorations.Underline) ? "1" : "0";
                            string st = (td != DependencyProperty.UnsetValue && td == TextDecorations.Strikethrough) ? "1" : "0";
                            double sizeVal = (sz != DependencyProperty.UnsetValue) ? (double)sz : 14.0;
                            string size = sizeVal.ToString();
                            string font = "Segoe UI";
                            bool fontIsInstalled = true;
                            if (ff != DependencyProperty.UnsetValue) {
                                string rawFont = ff.ToString();
                                // Determine if the selected text contains CJK characters
                                bool selectionHasCJK = false;
                                try {
                                    string selText = r.Text;
                                    if (!string.IsNullOrEmpty(selText)) {
                                        foreach (char ch in selText) {
                                            if (ch > 127) { selectionHasCJK = true; break; }
                                        }
                                    }
                                    if (!selectionHasCJK) {
                                        // No text selected or no CJK in selection — check the Run at caret
                                        var caretPos = r.Start;
                                        if (caretPos != null) {
                                            // Walk the parent chain to find the enclosing Run
                                            DependencyObject parent = caretPos.Parent;
                                            while (parent != null && !(parent is System.Windows.Documents.Run)) {
                                                parent = LogicalTreeHelper.GetParent(parent);
                                            }
                                            if (parent is System.Windows.Documents.Run) {
                                                string runText = ((System.Windows.Documents.Run)parent).Text;
                                                if (!string.IsNullOrEmpty(runText)) {
                                                    foreach (char ch in runText) {
                                                        if (ch > 127) { selectionHasCJK = true; break; }
                                                    }
                                                }
                                            }
                                        }
                                    }
                                } catch { }

                                // Parse the comma-separated font chain
                                var fontParts = rawFont.Split(new[] { ',' }, StringSplitOptions.RemoveEmptyEntries);
                                string primaryFont = "";
                                if (selectionHasCJK && fontParts.Length > 0) {
                                    // For CJK text, find the first CJK-capable font in the chain
                                    string cjkFont = null;
                                    foreach (var fp in fontParts) {
                                        string candidate = fp.Trim();
                                        int hashIdx = candidate.IndexOf('#');
                                        if (hashIdx >= 0) candidate = candidate.Substring(hashIdx + 1);
                                        // Check if this looks like a CJK font
                                        bool isCJK = false;
                                        foreach (char ch in candidate) {
                                            if (ch > 127) { isCJK = true; break; }
                                        }
                                        if (!isCJK) {
                                            string lower = candidate.ToLower();
                                            if (lower.Contains("sim") || lower.Contains("song") || lower.Contains("hei") || 
                                                lower.Contains("kai") || lower.Contains("ming") || lower.Contains("yahei") ||
                                                lower.Contains("gothic") || lower.Contains("malgun") || lower.Contains("meiryo") ||
                                                lower.Contains("dotum") || lower.Contains("batang") || lower.Contains("gulim") ||
                                                lower.Contains("fang")) {
                                                isCJK = true;
                                            }
                                        }
                                        if (isCJK) { cjkFont = candidate; break; }
                                    }
                                    primaryFont = cjkFont ?? fontParts[0].Trim();
                                } else if (fontParts.Length > 0) {
                                    primaryFont = fontParts[0].Trim();
                                }
                                // If per-user font path, extract the actual font name after '#'
                                int hashIdx2 = primaryFont.IndexOf('#');
                                if (hashIdx2 >= 0) {
                                    primaryFont = primaryFont.Substring(hashIdx2 + 1);
                                }
                                // Check if primary font is actually installed via WPF or alias
                                fontIsInstalled = IsFontInstalledWithAlias(primaryFont, GetInstalledFonts());
                                // Prefix with ! if not installed so AHK can show the fallback indicator
                                font = fontIsInstalled ? primaryFont : ("!" + primaryFont);
                            }
                            
                            string style = "Body";
                            if (sz != DependencyProperty.UnsetValue) {
                                double dSz = (double)sz;
                                FontWeight w = (fw != DependencyProperty.UnsetValue) ? (FontWeight)fw : FontWeights.Normal;
                                if (dSz >= 24 && w >= FontWeights.Bold) style = "H1";
                                else if (dSz >= 20 && w >= FontWeights.SemiBold) style = "H2";
                                else if (dSz >= 16 && w >= FontWeights.SemiBold) style = "H3";
                                else if (dSz >= 14 && w >= FontWeights.SemiBold) style = "H4";
                                else if (dSz >= 12 && w >= FontWeights.SemiBold) style = "H5";
                                else if (dSz >= 11 && w >= FontWeights.SemiBold) style = "H6";
                            }
                            
                            string fmt = string.Format("B:{0},I:{1},U:{2},S:{3},Size:{4},Style:{5},Font:{6}", b, i, u, st, size, style, font);
                            SendToAhk(string.Format("EVENT|{0}|{1}|SelectionFormat|{2}\n", winId, ((FrameworkElement)ctrl).Name, BridgeUtil.LengthPrefix(fmt)));
                        };

                        // Debouncer for page break spacer updates
                        var spacerTimer = new System.Windows.Threading.DispatcherTimer();
                        spacerTimer.Interval = TimeSpan.FromMilliseconds(1500);
                        spacerTimer.Tick += (s2, e2) => {
                            spacerTimer.Stop();
                            string currentMode = "paper";
                            if (_docViewModes.ContainsKey(rtb.Name)) {
                                currentMode = _docViewModes[rtb.Name];
                            }
                            if (currentMode != "paper") return;

                            var pageB = win.FindName(rtb.Name + "_PageBorder") as System.Windows.Controls.Border;
                            if (pageB != null) {
                                var containerEl = win.FindName(rtb.Name + "_Container") as FrameworkElement;
                                string thm = (containerEl != null && containerEl.Tag is string) ? (string)containerEl.Tag : "Normal";
                                _InsertPageBreakSpacers(rtb, thm);
                            }
                        };

                        rtb.TextChanged += (s, e) => {
                            if (!_isUpdatingSpacers) {
                                spacerTimer.Stop();
                                spacerTimer.Start();
                            }
                        };

                        // Setup click listener on outer ScrollViewer to focus RTB
                        Action wireScrollViewer = () => {
                            FrameworkElement walkUp = rtb.Parent as FrameworkElement;
                            ScrollViewer editorSv = null;
                            while (walkUp != null) {
                                if (walkUp is ScrollViewer) { editorSv = (ScrollViewer)walkUp; break; }
                                walkUp = System.Windows.Media.VisualTreeHelper.GetParent(walkUp) as FrameworkElement;
                            }
                            if (editorSv != null && editorSv.Tag == null) {
                                editorSv.MouseLeftButtonDown += (s2, e2) => {
                                    if (e2.OriginalSource == editorSv || e2.OriginalSource is Grid || e2.OriginalSource is System.Windows.Controls.Border) {
                                        rtb.Focus();
                                        System.Windows.Input.Keyboard.Focus(rtb);
                                    }
                                };
                                editorSv.Tag = "wired";
                            }
                        };

                        if (rtb.IsLoaded) {
                            wireScrollViewer();
                        } else {
                            rtb.Loaded += (s, e) => wireScrollViewer();
                        }

                        rtb.Tag = "wired";
                    }
                    string docCmd = parts[1].Substring(4);
                    string docVal = parts.Length > 2 ? parts[2] : "";
                    switch (docCmd) {
                        case "Import": {
                            try {
                                string filePath = docVal;
                                if (System.IO.File.Exists(filePath)) {
                                    string ext = System.IO.Path.GetExtension(filePath).ToLower();
                                    FlowDocument doc = new FlowDocument();
                                    if (ext == ".docx") {
                                        doc = DocxToFlowDocument(filePath);
                                    } else if (ext == ".doc") {
                                        doc = DocToFlowDocument(filePath);
                                    } else if (ext == ".rtf") {
                                        var range = new TextRange(doc.ContentStart, doc.ContentEnd);
                                        using (var fs = new System.IO.FileStream(filePath, System.IO.FileMode.Open)) {
                                            range.Load(fs, DataFormats.Rtf);
                                        }
                                    } else if (ext == ".txt") {
                                        doc.Blocks.Add(new System.Windows.Documents.Paragraph(
                                            new System.Windows.Documents.Run(System.IO.File.ReadAllText(filePath))));
                                    }
                                    if (doc.Tag == null) {
                                        doc.Tag = new DocLayoutSettings {
                                            PageWidth = 816,
                                            PageHeight = 1056,
                                            PagePadding = new Thickness(96, 72, 96, 72)
                                        };
                                    }
                                    rtb.Document = doc;
                                    
                                    string configLang = "en-US";
                                    if (_spellCheckLangs.ContainsKey(rtb.Name)) {
                                        configLang = _spellCheckLangs[rtb.Name];
                                    }
                                    
                                    string langToApply = configLang;
                                    if (configLang == "auto") {
                                        langToApply = DetectLanguage(rtb);
                                    }
                                    
                                    try {
                                        var xmlLang = System.Windows.Markup.XmlLanguage.GetLanguage(langToApply);
                                        rtb.Language = xmlLang;
                                        rtb.Document.Language = xmlLang;
                                        bool wasEnabled = rtb.SpellCheck.IsEnabled;
                                        rtb.SpellCheck.IsEnabled = false;
                                        rtb.SpellCheck.IsEnabled = wasEnabled;
                                    } catch { }

                                    string viewMode = "paper";
                                    if (_docViewModes.ContainsKey(rtb.Name)) {
                                        viewMode = _docViewModes[rtb.Name];
                                    } else {
                                        _docViewModes[rtb.Name] = viewMode;
                                    }
                                    var containerEl = win.FindName(rtb.Name + "_Container") as FrameworkElement;
                                    string currentTheme = (containerEl != null && containerEl.Tag is string) ? (string)containerEl.Tag : "Normal";
                                    ApplyViewMode(rtb, viewMode, currentTheme, win);
                                    SendToAhk("EVENT|" + winId + "|" + ((FrameworkElement)ctrl).Name + "|DocumentLoaded|" + BridgeUtil.LengthPrefix(filePath) + "\n");
                                    SendSpellCheckInfo(rtb, winId, ((FrameworkElement)ctrl).Name);
                                }
                            } catch (Exception ex) {
                                SendToAhk("EVENT|" + winId + "|" + ((FrameworkElement)ctrl).Name + "|DocumentError|" + BridgeUtil.LengthPrefix(ex.Message) + "\n");
                            }
                            break;
                        }
                        case "Export": {
                            try {
                                // Strip page break spacers before saving
                                bool hadSpacers = _pageBreakSpacers.Count > 0;
                                _RemovePageBreakSpacers(rtb);
                                
                                // Get the active document (might be in FlowDocumentReader if in Page/TwoUp view)
                                string rtbN = ((FrameworkElement)ctrl).Name;
                                var pageReader = win.FindName(rtbN + "_PageReader") as FlowDocumentReader;
                                FlowDocument exportDoc = rtb.Document;
                                if (pageReader != null && pageReader.Document != null && pageReader.Visibility == Visibility.Visible) {
                                    exportDoc = pageReader.Document;
                                }
                                
                                string filePath = docVal;
                                string ext = System.IO.Path.GetExtension(filePath).ToLower();
                                if (ext == ".docx") {
                                    FlowDocumentToDocx(exportDoc, filePath);
                                } else if (ext == ".rtf") {
                                    var range = new TextRange(exportDoc.ContentStart, exportDoc.ContentEnd);
                                    using (var fs = new System.IO.FileStream(filePath, System.IO.FileMode.Create)) {
                                        range.Save(fs, DataFormats.Rtf);
                                    }
                                } else {
                                    var range = new TextRange(exportDoc.ContentStart, exportDoc.ContentEnd);
                                    System.IO.File.WriteAllText(filePath, range.Text);
                                }
                                SendToAhk("EVENT|" + winId + "|" + ((FrameworkElement)ctrl).Name + "|DocumentSaved|" + BridgeUtil.LengthPrefix(filePath) + "\n");
                                
                                // Re-insert spacers if we were in page view
                                if (hadSpacers) {
                                    var containerEl2 = win.FindName(((FrameworkElement)ctrl).Name + "_Container") as FrameworkElement;
                                    string thm = (containerEl2 != null && containerEl2.Tag is string) ? (string)containerEl2.Tag : "Normal";
                                    _InsertPageBreakSpacers(rtb, thm);
                                }
                            } catch (Exception ex) {
                                SendToAhk("EVENT|" + winId + "|" + ((FrameworkElement)ctrl).Name + "|DocumentError|" + BridgeUtil.LengthPrefix(ex.Message) + "\n");
                            }
                            break;
                        }
                        case "Format": {
                            ApplyDocFormat(rtb, docVal);
                            break;
                        }
                        case "FormatStyle": {
                            var r = rtb.Selection;
                            if (docVal == "H1") {
                                r.ApplyPropertyValue(TextElement.FontSizeProperty, 24.0);
                                r.ApplyPropertyValue(TextElement.FontWeightProperty, FontWeights.Bold);
                            } else if (docVal == "H2") {
                                r.ApplyPropertyValue(TextElement.FontSizeProperty, 20.0);
                                r.ApplyPropertyValue(TextElement.FontWeightProperty, FontWeights.SemiBold);
                            } else if (docVal == "H3") {
                                r.ApplyPropertyValue(TextElement.FontSizeProperty, 16.0);
                                r.ApplyPropertyValue(TextElement.FontWeightProperty, FontWeights.SemiBold);
                            } else if (docVal == "H4") {
                                r.ApplyPropertyValue(TextElement.FontSizeProperty, 14.0);
                                r.ApplyPropertyValue(TextElement.FontWeightProperty, FontWeights.SemiBold);
                            } else if (docVal == "H5") {
                                r.ApplyPropertyValue(TextElement.FontSizeProperty, 12.0);
                                r.ApplyPropertyValue(TextElement.FontWeightProperty, FontWeights.SemiBold);
                            } else if (docVal == "H6") {
                                r.ApplyPropertyValue(TextElement.FontSizeProperty, 11.0);
                                r.ApplyPropertyValue(TextElement.FontWeightProperty, FontWeights.SemiBold);
                            } else {
                                r.ApplyPropertyValue(TextElement.FontSizeProperty, 14.0);
                                r.ApplyPropertyValue(TextElement.FontWeightProperty, FontWeights.Normal);
                            }
                            break;
                        }
                        case "InsertTable": {
                            string[] dims = docVal.Split(',');
                            int rows = 3, cols = 3;
                            if (dims.Length >= 2) { int.TryParse(dims[0], out rows); int.TryParse(dims[1], out cols); }
                            var table = new System.Windows.Documents.Table();
                            table.BorderBrush = new System.Windows.Media.SolidColorBrush(System.Windows.Media.Color.FromRgb(180, 180, 180));
                            table.BorderThickness = new Thickness(1);
                            table.CellSpacing = 0;
                            table.Margin = new Thickness(0, 10, 0, 10);
                            for (int c = 0; c < cols; c++) {
                                table.Columns.Add(new System.Windows.Documents.TableColumn { Width = new GridLength(1, GridUnitType.Star) });
                            }
                            var rg = new System.Windows.Documents.TableRowGroup();
                            for (int r = 0; r < rows; r++) {
                                var row = new System.Windows.Documents.TableRow();
                                for (int c = 0; c < cols; c++) {
                                    var cellPara = new System.Windows.Documents.Paragraph(new System.Windows.Documents.Run(r == 0 ? "Header" : ""));
                                    cellPara.Margin = new Thickness(0);
                                    if (r == 0) cellPara.TextAlignment = System.Windows.TextAlignment.Center;
                                    var cell = new System.Windows.Documents.TableCell(cellPara);
                                    cell.BorderBrush = new System.Windows.Media.SolidColorBrush(System.Windows.Media.Color.FromRgb(180, 180, 180));
                                    cell.BorderThickness = new Thickness(0.5);
                                    cell.Padding = new Thickness(10, 8, 10, 8);
                                    if (r == 0) {
                                        cell.Background = new System.Windows.Media.SolidColorBrush(System.Windows.Media.Color.FromRgb(68, 114, 196));
                                        cell.Foreground = System.Windows.Media.Brushes.White;
                                        cellPara.FontWeight = FontWeights.Bold;
                                    }
                                    row.Cells.Add(cell);
                                }
                                rg.Rows.Add(row);
                            }
                            table.RowGroups.Add(rg);
                            
                            var currentPara = rtb.CaretPosition.Paragraph;
                            if (currentPara != null) {
                                rtb.Document.Blocks.InsertAfter(currentPara, table);
                            } else {
                                rtb.Document.Blocks.Add(table);
                            }
                            break;
                        }
                        case "GetOutline": {
                            string rtbN = ((FrameworkElement)ctrl).Name;
                            var pageReader = win.FindName(rtbN + "_PageReader") as FlowDocumentReader;
                            FlowDocument activeDoc = rtb.Document;
                            if (pageReader != null && pageReader.Document != null && pageReader.Visibility == Visibility.Visible) {
                                activeDoc = pageReader.Document;
                            }
                            //System.IO.File.WriteAllText(@"c:\projects\ahk\ahk-xaml\examples\clones\outline_debug.txt", "--- GET OUTLINE START ---\n");
                            System.Text.StringBuilder sb = new System.Text.StringBuilder();
                            int pIdx = 0;
                            System.Windows.Documents.TextPointer ptr = activeDoc.ContentStart;
                            while (ptr != null && ptr.CompareTo(rtb.Document.ContentEnd) < 0) {
                                if (ptr.GetPointerContext(LogicalDirection.Forward) == TextPointerContext.ElementStart) {
                                    System.Windows.Documents.TextElement element = ptr.GetAdjacentElement(LogicalDirection.Forward) as System.Windows.Documents.TextElement;
                                    System.Windows.Documents.Paragraph p = element as System.Windows.Documents.Paragraph;
                                    if (p != null) {
                                        var range = new TextRange(p.ContentStart, p.ContentEnd);
                                        string headingText = range.Text.Trim();
                                        int nlIdx = headingText.IndexOf('\n');
                                        if (nlIdx > 0) headingText = headingText.Substring(0, nlIdx).Trim();
                                        
                                        if (!string.IsNullOrEmpty(headingText) && headingText.Length < 100) {
                                            bool isHeading = false;
                                            string level = "H2";
                                            
                                            double effSize = p.FontSize;
                                            FontWeight effWeight = p.FontWeight;
                                            
                                            double maxEffSize = p.FontSize;
                                            FontWeight maxEffWeight = p.FontWeight;

                                            System.Windows.Documents.TextPointer pointer = p.ContentStart;
                                            while (pointer != null && pointer.CompareTo(p.ContentEnd) < 0) {
                                                if (pointer.GetPointerContext(LogicalDirection.Forward) == TextPointerContext.Text) {
                                                    string runText = pointer.GetTextInRun(LogicalDirection.Forward);
                                                    if (runText.Trim().Length > 0) {
                                                        System.Windows.Documents.TextElement textElement = pointer.Parent as System.Windows.Documents.TextElement;
                                                        if (textElement != null) {
                                                            if (textElement.FontSize > maxEffSize) {
                                                                maxEffSize = textElement.FontSize;
                                                                maxEffWeight = textElement.FontWeight;
                                                            } else if (textElement.FontSize == maxEffSize && textElement.FontWeight > maxEffWeight) {
                                                                maxEffWeight = textElement.FontWeight;
                                                            }
                                                        }
                                                    }
                                                }
                                                pointer = pointer.GetNextContextPosition(LogicalDirection.Forward);
                                            }
                                            
                                            effSize = maxEffSize;
                                            effWeight = maxEffWeight;

                                            bool isHeavy = (effWeight == FontWeights.Bold || effWeight == FontWeights.SemiBold || effWeight == FontWeights.Black || effWeight == FontWeights.ExtraBold);
                                            if (effSize >= 25.5) {
                                                isHeading = true;
                                                level = "H1";
                                            } else if (effSize >= 23.5) {
                                                isHeading = true;
                                                level = "H2";
                                            } else if (effSize >= 19.5) {
                                                isHeading = true;
                                                level = "H3";
                                            } else if (effSize >= 15.5) {
                                                isHeading = true;
                                                level = "H4";
                                            } else if (effSize >= 13.5 && isHeavy) {
                                                isHeading = true;
                                                level = "H5";
                                            } else if (effSize >= 11.5 && isHeavy) {
                                                isHeading = true;
                                                level = "H6";
                                            } else if (effSize >= 10.5 && isHeavy) {
                                                isHeading = true;
                                                level = "H6";
                                            } else if (isHeavy) {
                                                isHeading = true;
                                                level = "H3";
                                            }
                                            
                                            //System.IO.File.AppendAllText(@"c:\projects\ahk\ahk-xaml\examples\clones\outline_debug.txt", string.Format("[{0}] Text='{1}' Size={2} Weight={3} isHeading={4}\n", pIdx, headingText, effSize, effWeight, isHeading));
                                            
                                            if (isHeading) {
                                                sb.Append(pIdx + "," + level + "," + headingText + "\n");
                                            }
                                        }
                                        pIdx++;
                                    }
                                }
                                ptr = ptr.GetNextContextPosition(LogicalDirection.Forward);
                            }
                            string base64Outline = Convert.ToBase64String(System.Text.Encoding.UTF8.GetBytes(sb.ToString()));
                            SendToAhk("EVENT|" + winId + "|" + ((FrameworkElement)ctrl).Name + "|Outline|" + base64Outline + "\n");
                            break;
                        }
                        case "GoToBlock": {
                            try {
                                string type = "paragraph";
                                int targetIdx = 0;
                                if (docVal.Contains(":")) {
                                    string[] pts = docVal.Split(':');
                                    type = pts[0].ToLower();
                                    int.TryParse(pts[1], out targetIdx);
                                } else {
                                    int.TryParse(docVal, out targetIdx);
                                }
                                
                                int currentIdx = 0;
                                System.Windows.Documents.TextElement foundElement = null;

                                if (type == "paragraph") {
                                    TraverseBlocks(rtb.Document.Blocks, (block) => {
                                        if (foundElement != null) return;
                                        if (block is System.Windows.Documents.Paragraph) {
                                            if (currentIdx == targetIdx) {
                                                foundElement = (System.Windows.Documents.Paragraph)block;
                                            }
                                            currentIdx++;
                                        }
                                    });
                                } else if (type == "table") {
                                    TraverseBlocks(rtb.Document.Blocks, (block) => {
                                        if (foundElement != null) return;
                                        if (block is System.Windows.Documents.Table) {
                                            if (currentIdx == targetIdx) {
                                                foundElement = (System.Windows.Documents.Table)block;
                                            }
                                            currentIdx++;
                                        }
                                    });
                                } else if (type == "hyperlink") {
                                    TraverseBlocks(rtb.Document.Blocks, (block) => {
                                        if (foundElement != null) return;
                                        if (block is System.Windows.Documents.Paragraph) {
                                            var p = (System.Windows.Documents.Paragraph)block;
                                            TraverseInlines(p.Inlines, (inline) => {
                                                if (foundElement != null) return;
                                                if (inline is System.Windows.Documents.Hyperlink) {
                                                    if (currentIdx == targetIdx) {
                                                        foundElement = (System.Windows.Documents.Hyperlink)inline;
                                                    }
                                                    currentIdx++;
                                                }
                                            });
                                        }
                                    });
                                }

                                if (foundElement != null) {
                                    rtb.CaretPosition = foundElement.ContentStart;
                                    rtb.Selection.Select(foundElement.ContentStart, foundElement.ContentEnd);
                                    rtb.Focus();
                                    try {
                                        var rect = rtb.CaretPosition.GetCharacterRect(System.Windows.Documents.LogicalDirection.Forward);
                                        if (rect.Top != 0 || rect.Bottom != 0) {
                                            double targetOffset = rtb.VerticalOffset + rect.Top - 30;
                                            if (targetOffset < 0) targetOffset = 0;
                                            rtb.ScrollToVerticalOffset(targetOffset);
                                        } else {
                                            foundElement.BringIntoView();
                                        }
                                    } catch {
                                        try { foundElement.BringIntoView(); } catch {}
                                    }
                                }
                            } catch {}
                            break;
                        }
                        case "InsertImage": {
                            try {
                                if (System.IO.File.Exists(docVal)) {
                                    var bi = new System.Windows.Media.Imaging.BitmapImage(new Uri(docVal));
                                    var img = new System.Windows.Controls.Image { Source = bi, MaxWidth = 600, Stretch = System.Windows.Media.Stretch.Uniform };
                                    img.Cursor = System.Windows.Input.Cursors.SizeNWSE;
                                    
                                    // Add right-click context menu
                                    var ctxMenu = new ContextMenu();
                                    var miSmall = new MenuItem { Header = "Resize: Small (200px)" };
                                    var miMedium = new MenuItem { Header = "Resize: Medium (400px)" };
                                    var miLarge = new MenuItem { Header = "Resize: Large (600px)" };
                                    var miOriginal = new MenuItem { Header = "Resize: Original" };
                                    var miDelete = new MenuItem { Header = "Delete Image" };
                                    var miCopy = new MenuItem { Header = "Copy Image" };
                                    
                                    miSmall.Click += (s, e) => { img.MaxWidth = 200; img.Width = 200; };
                                    miMedium.Click += (s, e) => { img.MaxWidth = 400; img.Width = 400; };
                                    miLarge.Click += (s, e) => { img.MaxWidth = 600; img.Width = 600; };
                                    miOriginal.Click += (s, e) => { img.ClearValue(FrameworkElement.MaxWidthProperty); img.ClearValue(FrameworkElement.WidthProperty); };
                                    miDelete.Click += (s, e) => {
                                        try {
                                            var parent = LogicalTreeHelper.GetParent(img) as InlineUIContainer;
                                            if (parent != null) {
                                                var para = parent.Parent as System.Windows.Documents.Paragraph;
                                                if (para != null) para.Inlines.Remove(parent);
                                            }
                                        } catch { }
                                    };
                                    miCopy.Click += (s, e) => {
                                        try {
                                            Clipboard.SetImage(bi);
                                        } catch { }
                                    };
                                    
                                    ctxMenu.Items.Add(miSmall);
                                    ctxMenu.Items.Add(miMedium);
                                    ctxMenu.Items.Add(miLarge);
                                    ctxMenu.Items.Add(miOriginal);
                                    ctxMenu.Items.Add(new Separator());
                                    ctxMenu.Items.Add(miCopy);
                                    ctxMenu.Items.Add(miDelete);
                                    img.ContextMenu = ctxMenu;
                                    
                                    // Mouse-drag resizing: drag the image to resize proportionally
                                    bool isResizing = false;
                                    double startX = 0, startW = 0;
                                    img.MouseLeftButtonDown += (s, e) => {
                                        if (System.Windows.Input.Keyboard.Modifiers == System.Windows.Input.ModifierKeys.Shift) {
                                            isResizing = true;
                                            startX = e.GetPosition(img).X;
                                            startW = img.ActualWidth > 0 ? img.ActualWidth : 300;
                                            img.CaptureMouse();
                                            e.Handled = true;
                                        }
                                    };
                                    img.MouseMove += (s, e) => {
                                        if (isResizing) {
                                            double dx = e.GetPosition(img).X - startX;
                                            double newW = Math.Max(50, startW + dx);
                                            img.Width = newW;
                                            img.MaxWidth = newW;
                                            e.Handled = true;
                                        }
                                    };
                                    img.MouseLeftButtonUp += (s, e) => {
                                        if (isResizing) {
                                            isResizing = false;
                                            img.ReleaseMouseCapture();
                                            e.Handled = true;
                                        }
                                    };
                                    
                                    var container = new InlineUIContainer(img, rtb.CaretPosition);
                                }
                            } catch { }
                            break;
                        }
                        case "InsertHR": {
                            var line = new System.Windows.Documents.Paragraph();
                            line.BorderBrush = System.Windows.Media.Brushes.Gray;
                            line.BorderThickness = new Thickness(0, 0, 0, 1);
                            line.Margin = new Thickness(0, 10, 0, 10);
                            rtb.Document.Blocks.Add(line);
                            break;
                        }
                        case "SetLineSpacing": {
                            double spacingMultiplier;
                            if (double.TryParse(docVal, System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture, out spacingMultiplier)) {
                                // Resolve grid line height
                                var lsSettings = rtb.Document.Tag as DocLayoutSettings;
                                double gridLH = 0;
                                if (lsSettings != null && lsSettings.LinePitch > 0) {
                                    gridLH = (lsSettings.LinePitch / 20.0) * (96.0 / 72.0);
                                }
                                // Apply to all paragraphs recursively
                                _ApplyLineSpacingToBlocks(rtb.Document.Blocks, spacingMultiplier, gridLH);
                                // Store multiplier for future reference
                                if (lsSettings != null) {
                                    lsSettings.LineSpacingOverride = spacingMultiplier;
                                }
                                // Re-insert page break spacers if in paper mode
                                if (_docViewModes.ContainsKey(rtb.Name) && _docViewModes[rtb.Name] == "paper") {
                                    var containerEl2 = win.FindName(rtb.Name + "_Container") as FrameworkElement;
                                    string thm2 = (containerEl2 != null && containerEl2.Tag is string) ? (string)containerEl2.Tag : "Normal";
                                    rtb.Dispatcher.BeginInvoke(new Action(() => {
                                        _InsertPageBreakSpacers(rtb, thm2);
                                    }), System.Windows.Threading.DispatcherPriority.Background);
                                }
                            }
                            break;
                        }
                        case "InsertLink": {
                            try {
                                string linkUrl = docVal;
                                string displayText = "";
                                if (!rtb.Selection.IsEmpty) {
                                    displayText = rtb.Selection.Text;
                                }
                                if (string.IsNullOrEmpty(displayText)) {
                                    displayText = linkUrl;
                                }
                                var linkRun = new System.Windows.Documents.Run(displayText);
                                var hyperlink = new System.Windows.Documents.Hyperlink(linkRun, rtb.CaretPosition);
                                try { hyperlink.NavigateUri = new Uri(linkUrl, UriKind.RelativeOrAbsolute); } catch { }
                                hyperlink.Foreground = new System.Windows.Media.SolidColorBrush(
                                    System.Windows.Media.Color.FromRgb(17, 85, 204));
                                hyperlink.ToolTip = linkUrl;
                                hyperlink.Cursor = System.Windows.Input.Cursors.Hand;
                                hyperlink.RequestNavigate += (s, e) => {
                                    try { System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo(e.Uri.AbsoluteUri) { UseShellExecute = true }); } catch { }
                                    e.Handled = true;
                                };
                            } catch { }
                            break;
                        }
                        case "GetWordCount": {
                            string rtbN = ((FrameworkElement)ctrl).Name;
                            var pageReader = win.FindName(rtbN + "_PageReader") as FlowDocumentReader;
                            FlowDocument activeDoc = rtb.Document;
                            if (pageReader != null && pageReader.Document != null && pageReader.Visibility == Visibility.Visible) {
                                activeDoc = pageReader.Document;
                            }
                            var range = new TextRange(activeDoc.ContentStart, activeDoc.ContentEnd);
                            string wcText = range.Text;
                            int words = wcText.Split(new[] { ' ', '\n', '\r', '\t' }, StringSplitOptions.RemoveEmptyEntries).Length;
                            int chars = wcText.Length;
                            SendToAhk("EVENT|" + winId + "|" + ((FrameworkElement)ctrl).Name + "|WordCount|" + BridgeUtil.LengthPrefix(words + "," + chars) + "\n");
                            break;
                        }
                        case "Zoom": {
                            double zoom;
                            if (double.TryParse(docVal, out zoom)) {
                                var parent = System.Windows.Media.VisualTreeHelper.GetParent(rtb) as FrameworkElement;
                                if (parent == null) parent = rtb;
                                var st = parent.LayoutTransform as System.Windows.Media.ScaleTransform;
                                if (st == null) {
                                    st = new System.Windows.Media.ScaleTransform(1, 1);
                                    parent.LayoutTransform = st;
                                }
                                st.ScaleX = zoom / 100.0;
                                st.ScaleY = zoom / 100.0;
                            }
                            break;
                        }
                        case "NewDocument": {
                            rtb.Document = new FlowDocument();
                            rtb.Document.FontFamily = new System.Windows.Media.FontFamily("Segoe UI, Segoe UI Emoji, Segoe UI Symbol");
                            rtb.Document.FontSize = 14;
                            
                            string viewMode = "paper";
                            if (_docViewModes.ContainsKey(rtb.Name)) {
                                viewMode = _docViewModes[rtb.Name];
                            } else {
                                _docViewModes[rtb.Name] = viewMode;
                            }
                            
                            var containerEl = win.FindName(rtb.Name + "_Container") as FrameworkElement;
                            string currentTheme = (containerEl != null && containerEl.Tag is string) ? (string)containerEl.Tag : "Normal";
                            
                            ApplyViewMode(rtb, viewMode, currentTheme, win);
                            break;
                        }
                        case "Undo":
                            rtb.Undo();
                            break;
                        case "Redo":
                            rtb.Redo();
                            break;
                        case "SelectAll": {
                            rtb.SelectAll();
                            break;
                        }
                        case "FindNext": {
                            string fnQuery = docVal; StringComparison fnCmp = StringComparison.OrdinalIgnoreCase;
                            int fnMc = docVal.IndexOf("|||MC:"); if (fnMc >= 0) { fnQuery = docVal.Substring(0, fnMc); fnCmp = docVal.Substring(fnMc + 6) == "1" ? StringComparison.Ordinal : StringComparison.OrdinalIgnoreCase; }
                            if (!string.IsNullOrEmpty(fnQuery)) {
                                var map = BuildCharPositionMap(rtb.Document);
                                var sb = new StringBuilder();
                                foreach (var cp in map) sb.Append(cp.Character);
                                string plainText = sb.ToString();

                                TextPointer currentStart = rtb.Selection.IsEmpty ? rtb.Document.ContentStart : rtb.Selection.End;
                                int searchStartIdx = 0;
                                for (int i = 0; i < map.Count; i++) { if (map[i].Start.CompareTo(currentStart) >= 0) { searchStartIdx = i; break; } }

                                int idx = plainText.IndexOf(fnQuery, searchStartIdx, fnCmp);
                                if (idx < 0) idx = plainText.IndexOf(fnQuery, 0, fnCmp);

                                if (idx >= 0) {
                                    TextPointer start = map[idx].Start;
                                    TextPointer end = map[idx + fnQuery.Length - 1].End;
                                    if (start != null && end != null) {
                                        if (_activeMatchRange != null) { try { _activeMatchRange.ApplyPropertyValue(TextElement.BackgroundProperty, _highlightBrush); } catch { } }
                                        _activeMatchRange = new TextRange(start, end);
                                        _activeMatchRange.ApplyPropertyValue(TextElement.BackgroundProperty, _activeMatchBrush);
                                        rtb.Focus();
                                        rtb.Selection.Select(start, end); 
                                        if (start.Paragraph != null) start.Paragraph.BringIntoView(); 
                                    }
                                }
                            }
                            break;
                        }
                        case "FindPrevious": {
                            string fpQuery = docVal; StringComparison fpCmp = StringComparison.OrdinalIgnoreCase;
                            int fpMc = docVal.IndexOf("|||MC:"); if (fpMc >= 0) { fpQuery = docVal.Substring(0, fpMc); fpCmp = docVal.Substring(fpMc + 6) == "1" ? StringComparison.Ordinal : StringComparison.OrdinalIgnoreCase; }
                            if (!string.IsNullOrEmpty(fpQuery)) {
                                var map = BuildCharPositionMap(rtb.Document);
                                var sb = new StringBuilder();
                                foreach (var cp in map) sb.Append(cp.Character);
                                string plainText = sb.ToString();

                                TextPointer currentStart = rtb.Selection.IsEmpty ? rtb.Document.ContentEnd : rtb.Selection.Start;
                                int searchStartIdx = map.Count - 1;
                                for (int i = map.Count - 1; i >= 0; i--) { if (map[i].End.CompareTo(currentStart) <= 0) { searchStartIdx = i; break; } }

                                int idx = plainText.LastIndexOf(fpQuery, searchStartIdx, fpCmp);
                                if (idx < 0) idx = plainText.LastIndexOf(fpQuery, map.Count - 1, fpCmp);

                                if (idx >= 0) {
                                    TextPointer start = map[idx].Start;
                                    TextPointer end = map[idx + fpQuery.Length - 1].End;
                                    if (start != null && end != null) {
                                        if (_activeMatchRange != null) { try { _activeMatchRange.ApplyPropertyValue(TextElement.BackgroundProperty, _highlightBrush); } catch { } }
                                        _activeMatchRange = new TextRange(start, end);
                                        _activeMatchRange.ApplyPropertyValue(TextElement.BackgroundProperty, _activeMatchBrush);
                                        rtb.Focus();
                                        rtb.Selection.Select(start, end); 
                                        if (start.Paragraph != null) start.Paragraph.BringIntoView(); 
                                    }
                                }
                            }
                            break;
                        }
                        case "ReplaceCurrent": {
                            string[] rp = docVal.Split(new[] { "|||" }, StringSplitOptions.None);
                            if (rp.Length >= 2) {
                                string find = rp[0]; string replace = rp[1];
                                StringComparison rcCmp = StringComparison.OrdinalIgnoreCase;
                                for (int pi = 2; pi < rp.Length; pi++) { if (rp[pi] == "MC:1") rcCmp = StringComparison.Ordinal; }
                                
                                if (!rtb.Selection.IsEmpty && rtb.Selection.Text.Equals(find, rcCmp)) rtb.Selection.Text = replace;

                                var map = BuildCharPositionMap(rtb.Document);
                                var sb = new StringBuilder(); foreach (var cp in map) sb.Append(cp.Character);
                                string plainText = sb.ToString();
                                TextPointer currentStart = rtb.Selection.End;
                                int searchStartIdx = 0;
                                for (int i = 0; i < map.Count; i++) { if (map[i].Start.CompareTo(currentStart) >= 0) { searchStartIdx = i; break; } }
                                int idx = plainText.IndexOf(find, searchStartIdx, rcCmp);
                                if (idx < 0) idx = plainText.IndexOf(find, 0, rcCmp);
                                if (idx >= 0) {
                                    TextPointer start = map[idx].Start; TextPointer end = map[idx + find.Length - 1].End;
                                    if (start != null && end != null) { rtb.Selection.Select(start, end); if (start.Paragraph != null) start.Paragraph.BringIntoView(); }
                                }
                            }
                            break;
                        }
                        case "ReplaceAll": {
                            string[] rp = docVal.Split(new[] { "|||" }, StringSplitOptions.None);
                            if (rp.Length >= 2) {
                                string find = rp[0]; string replace = rp[1];
                                bool isPreview = rp.Length > 2 && rp[2] == "1";
                                bool raMatchCase = false;
                                for (int pi = 2; pi < rp.Length; pi++) { if (rp[pi] == "MC:1") raMatchCase = true; }
                                
                                if (isPreview) {
                                    if (_isPreviewActive) rtb.Undo();
                                    rtb.BeginChange();
                                    ReplaceAllBackward(rtb, find, replace, raMatchCase);
                                    rtb.EndChange();
                                    _isPreviewActive = true;
                                } else {
                                    rtb.BeginChange();
                                    ReplaceAllBackward(rtb, find, replace, raMatchCase);
                                    rtb.EndChange();
                                }
                            }
                            break;
                        }
                        case "HighlightFinds": {
                            // Parse match-case flag: value may end with |||MC:0 or |||MC:1
                            string hlQuery = docVal ?? "";
                            bool hlMatchCase = false;
                            int hlMcIdx = hlQuery.IndexOf("|||MC:");
                            if (hlMcIdx >= 0) { hlMatchCase = hlQuery.Substring(hlMcIdx + 6) == "1"; hlQuery = hlQuery.Substring(0, hlMcIdx); }

                            _pendingHighlightQuery = hlQuery;
                            _pendingHighlightMatchCase = hlMatchCase;
                            _pendingHighlightRtb = rtb;
                            if (_highlightDebounce == null) {
                                _highlightDebounce = new System.Windows.Threading.DispatcherTimer {
                                    Interval = TimeSpan.FromMilliseconds(200)
                                };
                                _highlightDebounce.Tick += (ds, de) => {
                                    _highlightDebounce.Stop();
                                    ClearSearchHighlights(_pendingHighlightRtb);
                                    if (!string.IsNullOrEmpty(_pendingHighlightQuery) && _pendingHighlightQuery.Length >= 2) {
                                        HighlightAllMatches(_pendingHighlightRtb, _pendingHighlightQuery, _pendingHighlightMatchCase);
                                    }
                                };
                            }
                            _highlightDebounce.Stop();
                            if (string.IsNullOrEmpty(hlQuery)) { 
                                ClearSearchHighlights(rtb); 
                                var tb = win.FindName(rtb.Name + "_MatchCount") as System.Windows.Controls.TextBlock;
                                if (tb != null) tb.Text = "";
                            } else { 
                                _highlightDebounce.Start(); 
                            }
                            break;
                        }
                        case "ConfirmReplace": {
                            _isPreviewActive = false;
                            break;
                        }
                        case "CancelReplace": {
                            if (_isPreviewActive) {
                                rtb.Undo();
                                _isPreviewActive = false;
                            }
                            break;
                        }
                        case "ApplyDarkMode": {
                            ApplyDarkModeToDocument(rtb.Document);
                            break;
                        }
                        case "RestoreColors": {
                            RestoreDocumentColors(rtb.Document);
                            break;
                        }
                        case "SetupToolbarResponsive": {
                            // Setup responsive toolbar: hide/show named groups based on window width
                            // docVal = comma-separated list of group names in order of priority (first hidden first)
                            // Format can be "MainGrp" or "MainGrp|PopoverGrp"
                            if (!string.IsNullOrEmpty(docVal)) {
                                string[] groupNames = docVal.Split(',');
                                // Thresholds (in window pixels): each group gets hidden below this width
                                double[] thresholds = new double[] { 860, 760, 660, 560, 460 };
                                
                                Action<double> evaluateWidth = (w) => {
                                    for (int gi = 0; gi < groupNames.Length; gi++) {
                                        string[] pairs = groupNames[gi].Trim().Split('|');
                                        var mainGrp = win.FindName(pairs[0]) as FrameworkElement;
                                        var popGrp = pairs.Length > 1 ? win.FindName(pairs[1]) as FrameworkElement : null;
                                        
                                        if (mainGrp != null) {
                                            double threshold = gi < thresholds.Length ? thresholds[gi] : 400;
                                            bool isVisible = w > threshold;
                                            mainGrp.Visibility = isVisible ? Visibility.Visible : Visibility.Collapsed;
                                            if (popGrp != null) {
                                                popGrp.Visibility = isVisible ? Visibility.Collapsed : Visibility.Visible;
                                            }
                                        }
                                    }
                                };

                                win.SizeChanged += (s, e) => {
                                    evaluateWidth(win.ActualWidth);
                                };
                                // Trigger initial evaluation
                                evaluateWidth(win.ActualWidth);
                            }
                            break;
                        }
                        case "QueryDOM": {
                            try {
                                string selector = docVal.ToLower();
                                StringBuilder sb = new StringBuilder();

                                if (selector == "headings") {
                                    int pIdx = 0;
                                    TraverseBlocks(rtb.Document.Blocks, (block) => {
                                        if (block is System.Windows.Documents.Paragraph) {
                                            var p = (System.Windows.Documents.Paragraph)block;
                                            string styleId = p.Tag as string ?? "";
                                            
                                            if (string.IsNullOrEmpty(styleId)) {
                                                if (p.FontWeight == FontWeights.Bold && p.FontSize > 14) {
                                                    styleId = "Heading1";
                                                }
                                            }
                                            
                                            string domText = new TextRange(p.ContentStart, p.ContentEnd).Text.Trim();
                                            bool isHeading = styleId.StartsWith("Heading", StringComparison.OrdinalIgnoreCase) || 
                                                             styleId.StartsWith("H", StringComparison.OrdinalIgnoreCase);
                                            
                                            if (!string.IsNullOrEmpty(domText) && isHeading) {
                                                sb.Append(pIdx + "|" + styleId + "|" + domText + "\n");
                                            }
                                            pIdx++;
                                        }
                                    });
                                } else if (selector == "hyperlinks") {
                                    int hlCount = 0;
                                    TraverseBlocks(rtb.Document.Blocks, (block) => {
                                        if (block is System.Windows.Documents.Paragraph) {
                                            var p = (System.Windows.Documents.Paragraph)block;
                                            TraverseInlines(p.Inlines, (inline) => {
                                                if (inline is System.Windows.Documents.Hyperlink) {
                                                    var hl = (System.Windows.Documents.Hyperlink)inline;
                                                    string url = hl.NavigateUri != null ? hl.NavigateUri.ToString() : "";
                                                    string domText = new TextRange(hl.ContentStart, hl.ContentEnd).Text.Trim();
                                                    if (string.IsNullOrEmpty(domText)) domText = url;
                                                    
                                                    string relId = "memHl_" + hlCount;
                                                    if (!string.IsNullOrEmpty(url)) {
                                                        sb.Append(domText + "|" + url + "|" + relId + "\n");
                                                    }
                                                    hlCount++;
                                                }
                                            });
                                        }
                                    });
                                } else if (selector == "tables") {
                                    int tIdx = 0;
                                    TraverseBlocks(rtb.Document.Blocks, (block) => {
                                        if (block is System.Windows.Documents.Table) {
                                            var t = (System.Windows.Documents.Table)block;
                                            int rows = 0;
                                            foreach (var rg in t.RowGroups) rows += rg.Rows.Count;
                                            
                                            int cols = 0;
                                            if (t.RowGroups.Count > 0 && t.RowGroups[0].Rows.Count > 0) {
                                                cols = t.RowGroups[0].Rows[0].Cells.Count;
                                            }
                                            
                                            string firstCellText = "";
                                            if (t.RowGroups.Count > 0 && t.RowGroups[0].Rows.Count > 0 && t.RowGroups[0].Rows[0].Cells.Count > 0) {
                                                var firstCell = t.RowGroups[0].Rows[0].Cells[0];
                                                firstCellText = new TextRange(firstCell.ContentStart, firstCell.ContentEnd).Text.Trim();
                                            }
                                            if (firstCellText.Length > 30) firstCellText = firstCellText.Substring(0, 27) + "...";
                                            
                                            sb.Append(tIdx + "|" + rows + "|" + cols + "|" + firstCellText + "\n");
                                            tIdx++;
                                        }
                                    });
                                } else if (selector == "paragraphs") {
                                    int pIdx = 0;
                                    TraverseBlocks(rtb.Document.Blocks, (block) => {
                                        if (block is System.Windows.Documents.Paragraph) {
                                            var p = (System.Windows.Documents.Paragraph)block;
                                            string domText = new TextRange(p.ContentStart, p.ContentEnd).Text.Trim();
                                            string style = p.Tag as string ?? "Normal";
                                            if (!string.IsNullOrEmpty(domText)) {
                                                sb.Append(pIdx + "|" + style + "|" + domText + "\n");
                                            }
                                            pIdx++;
                                        }
                                    });
                                } else if (selector == "fonts") {
                                    var uniqueFonts = new System.Collections.Generic.HashSet<string>();
                                    TraverseBlocks(rtb.Document.Blocks, (block) => {
                                        if (block is System.Windows.Documents.Paragraph) {
                                            var p = (System.Windows.Documents.Paragraph)block;
                                            if (p.FontFamily != null) uniqueFonts.Add(p.FontFamily.Source);
                                            TraverseInlines(p.Inlines, (inline) => {
                                                if (inline is System.Windows.Documents.Run) {
                                                    var run = (System.Windows.Documents.Run)inline;
                                                    if (run.FontFamily != null) uniqueFonts.Add(run.FontFamily.Source);
                                                } else if (inline is System.Windows.Documents.Hyperlink) {
                                                    var hl = (System.Windows.Documents.Hyperlink)inline;
                                                    if (hl.FontFamily != null) uniqueFonts.Add(hl.FontFamily.Source);
                                                }
                                            });
                                        }
                                    });
                                    foreach (var fName in uniqueFonts) {
                                        if (!string.IsNullOrEmpty(fName)) {
                                            sb.Append(fName + "\n");
                                        }
                                    }
                                }

                                string b64 = Convert.ToBase64String(Encoding.UTF8.GetBytes(sb.ToString()));
                                SendToAhk("EVENT|" + winId + "|" + ((FrameworkElement)ctrl).Name + "|PowerQueryDone|" + BridgeUtil.LengthPrefix(selector + "|" + b64) + "\n");
                            } catch (Exception ex) {
                                SendToAhk("EVENT|" + winId + "|" + ((FrameworkElement)ctrl).Name + "|PowerToolsError|" + BridgeUtil.LengthPrefix(ex.Message) + "\n");
                            }
                            break;
                        }
                        case "HighlightStyle": {
                            try {
                                string[] hp = docVal.Split('|');
                                if (hp.Length >= 2) {
                                    string styleId = hp[0];
                                    string colorName = hp[1];
                                    
                                    System.Windows.Media.Brush hlBrush = System.Windows.Media.Brushes.Yellow;
                                    try {
                                        hlBrush = (System.Windows.Media.Brush)new System.Windows.Media.BrushConverter().ConvertFromString(colorName);
                                    } catch {}

                                    TraverseBlocks(rtb.Document.Blocks, (block) => {
                                        if (block is System.Windows.Documents.Paragraph) {
                                            var p = (System.Windows.Documents.Paragraph)block;
                                            string pStyle = p.Tag as string ?? "";
                                            
                                            if (string.IsNullOrEmpty(pStyle)) {
                                                if (p.FontWeight == FontWeights.Bold && p.FontSize > 14) {
                                                    pStyle = "Heading1";
                                                }
                                            }

                                            if (string.Equals(pStyle, styleId, StringComparison.OrdinalIgnoreCase) || 
                                                (styleId == "Heading" && pStyle.StartsWith("Heading", StringComparison.OrdinalIgnoreCase))) {
                                                
                                                TraverseInlines(p.Inlines, (inline) => {
                                                    if (inline is System.Windows.Documents.Run) {
                                                        var run = (System.Windows.Documents.Run)inline;
                                                        run.Background = hlBrush;
                                                    }
                                                });
                                            }
                                        }
                                    });
                                }
                            } catch (Exception ex) {
                                SendToAhk("EVENT|" + winId + "|" + ((FrameworkElement)ctrl).Name + "|PowerToolsError|" + BridgeUtil.LengthPrefix(ex.Message) + "\n");
                            }
                            break;
                        }
                        case "AuditLinks": {
                            try {
                                StringBuilder sb = new StringBuilder();
                                int hlCount = 0;
                                
                                TraverseBlocks(rtb.Document.Blocks, (block) => {
                                    if (block is System.Windows.Documents.Paragraph) {
                                        var p = (System.Windows.Documents.Paragraph)block;
                                        TraverseInlines(p.Inlines, (inline) => {
                                            if (inline is System.Windows.Documents.Hyperlink) {
                                                var hl = (System.Windows.Documents.Hyperlink)inline;
                                                string url = hl.NavigateUri != null ? hl.NavigateUri.ToString() : "";
                                                string domText = new TextRange(hl.ContentStart, hl.ContentEnd).Text.Trim();
                                                if (string.IsNullOrEmpty(domText)) domText = url;
                                                
                                                string relId = "memHl_" + hlCount;
                                                if (!string.IsNullOrEmpty(url)) {
                                                    sb.Append(relId + "|" + url + "|" + domText + "\n");
                                                }
                                                hlCount++;
                                            }
                                        });
                                    }
                                });
                                
                                string b64 = Convert.ToBase64String(Encoding.UTF8.GetBytes(sb.ToString()));
                                SendToAhk("EVENT|" + winId + "|" + ((FrameworkElement)ctrl).Name + "|PowerAuditDone|" + BridgeUtil.LengthPrefix(b64) + "\n");
                            } catch (Exception ex) {
                                SendToAhk("EVENT|" + winId + "|" + ((FrameworkElement)ctrl).Name + "|PowerToolsError|" + BridgeUtil.LengthPrefix(ex.Message) + "\n");
                            }
                            break;
                        }
                        case "RewriteLinks": {
                            try {
                                string[] lines = docVal.Split('\n');
                                var replacements = new System.Collections.Generic.Dictionary<string, string>();
                                foreach (var line in lines) {
                                    if (string.IsNullOrEmpty(line)) continue;
                                    string[] parts2 = line.Split('|');
                                    if (parts2.Length >= 2) {
                                        replacements[parts2[0].Trim()] = parts2[1].Trim();
                                    }
                                }

                                if (replacements.Count > 0) {
                                    int hlCount = 0;
                                    TraverseBlocks(rtb.Document.Blocks, (block) => {
                                        if (block is System.Windows.Documents.Paragraph) {
                                            var p = (System.Windows.Documents.Paragraph)block;
                                            TraverseInlines(p.Inlines, (inline) => {
                                                if (inline is System.Windows.Documents.Hyperlink) {
                                                    var hl = (System.Windows.Documents.Hyperlink)inline;
                                                    string relId = "memHl_" + hlCount;
                                                    if (replacements.ContainsKey(relId)) {
                                                        string newUrl = replacements[relId];
                                                        try {
                                                            hl.NavigateUri = new Uri(newUrl, UriKind.RelativeOrAbsolute);
                                                            hl.ToolTip = newUrl;
                                                        } catch {}
                                                    }
                                                    hlCount++;
                                                }
                                            });
                                        }
                                    });
                                }
                            } catch (Exception ex) {
                                SendToAhk("EVENT|" + winId + "|" + ((FrameworkElement)ctrl).Name + "|PowerToolsError|" + BridgeUtil.LengthPrefix(ex.Message) + "\n");
                            }
                            break;
                        }
                        case "StandardizeFont": {
                            try {
                                string[] hp = docVal.Split('|');
                                if (hp.Length >= 2) {
                                    string fromFont = hp[0].Trim();
                                    string toFont = hp[1].Trim();
                                    var targetFamily = new System.Windows.Media.FontFamily(toFont);

                                    TraverseBlocks(rtb.Document.Blocks, (block) => {
                                        if (block is System.Windows.Documents.Paragraph) {
                                            var p = (System.Windows.Documents.Paragraph)block;
                                            if (p.FontFamily != null && string.Equals(p.FontFamily.Source, fromFont, StringComparison.OrdinalIgnoreCase)) {
                                                p.FontFamily = targetFamily;
                                            }
                                            TraverseInlines(p.Inlines, (inline) => {
                                                if (inline is System.Windows.Documents.Run) {
                                                    var run = (System.Windows.Documents.Run)inline;
                                                    if (run.FontFamily != null && string.Equals(run.FontFamily.Source, fromFont, StringComparison.OrdinalIgnoreCase)) {
                                                        run.FontFamily = targetFamily;
                                                    }
                                                } else if (inline is System.Windows.Documents.Hyperlink) {
                                                    var hl = (System.Windows.Documents.Hyperlink)inline;
                                                    if (hl.FontFamily != null && string.Equals(hl.FontFamily.Source, fromFont, StringComparison.OrdinalIgnoreCase)) {
                                                        hl.FontFamily = targetFamily;
                                                    }
                                                }
                                            });
                                        }
                                    });
                                }
                            } catch (Exception ex) {
                                SendToAhk("EVENT|" + winId + "|" + ((FrameworkElement)ctrl).Name + "|PowerToolsError|" + BridgeUtil.LengthPrefix(ex.Message) + "\n");
                            }
                            break;
                        }
                        case "CompileTemplate": {
                            try {
                                string[] lines = docVal.Split(new[] { '\n' }, StringSplitOptions.RemoveEmptyEntries);
                                if (lines.Length > 0) {
                                    System.Windows.Documents.Paragraph placeholder = null;
                                    System.Windows.Documents.BlockCollection parentCollection = null;
                                    int placeholderIdx = -1;

                                    Action<System.Windows.Documents.BlockCollection> searchCollection = null;
                                    searchCollection = (coll) => {
                                        if (placeholder != null) return;
                                        for (int i = 0; i < coll.Count; i++) {
                                            var b = coll.ElementAt(i);
                                            if (b is System.Windows.Documents.Paragraph) {
                                                var p = (System.Windows.Documents.Paragraph)b;
                                                string pText = new TextRange(p.ContentStart, p.ContentEnd).Text;
                                                if (pText.Contains("{{REPORT_TABLE}}")) {
                                                    placeholder = p;
                                                    parentCollection = coll;
                                                    placeholderIdx = i;
                                                    return;
                                                }
                                            } else if (b is System.Windows.Documents.Section) {
                                                searchCollection(((System.Windows.Documents.Section)b).Blocks);
                                            } else if (b is System.Windows.Documents.List) {
                                                foreach (var li in ((System.Windows.Documents.List)b).ListItems) {
                                                    searchCollection(li.Blocks);
                                                }
                                            } else if (b is System.Windows.Documents.Table) {
                                                foreach (var rg in ((System.Windows.Documents.Table)b).RowGroups) {
                                                    foreach (var row in rg.Rows) {
                                                        foreach (var cell in row.Cells) {
                                                            searchCollection(cell.Blocks);
                                                        }
                                                    }
                                                }
                                            }
                                        }
                                    };

                                    searchCollection(rtb.Document.Blocks);

                                    if (placeholder != null && parentCollection != null) {
                                        var table = new System.Windows.Documents.Table();
                                        table.BorderBrush = new System.Windows.Media.SolidColorBrush(System.Windows.Media.Color.FromRgb(180, 180, 180));
                                        table.BorderThickness = new Thickness(1);
                                        table.CellSpacing = 0;
                                        table.Margin = new Thickness(0, 8, 0, 8);
                                        
                                        string[] headers = lines[0].Split(',');
                                        int colCount = headers.Length;
                                        
                                        for (int i = 0; i < colCount; i++) {
                                            table.Columns.Add(new System.Windows.Documents.TableColumn { Width = new GridLength(1, GridUnitType.Star) });
                                        }

                                        var rg = new System.Windows.Documents.TableRowGroup();

                                        var headerRow = new System.Windows.Documents.TableRow();
                                        foreach (string colText in headers) {
                                            var cell = new System.Windows.Documents.TableCell();
                                            cell.BorderBrush = new System.Windows.Media.SolidColorBrush(System.Windows.Media.Color.FromRgb(180, 180, 180));
                                            cell.BorderThickness = new Thickness(0.5);
                                            cell.Padding = new Thickness(8, 6, 8, 6);
                                            cell.Background = new System.Windows.Media.SolidColorBrush(System.Windows.Media.Color.FromRgb(47, 85, 151));
                                            
                                            var p = new System.Windows.Documents.Paragraph();
                                            p.TextAlignment = System.Windows.TextAlignment.Center;
                                            var run = new System.Windows.Documents.Run(colText.Trim());
                                            run.FontWeight = FontWeights.Bold;
                                            run.Foreground = System.Windows.Media.Brushes.White;
                                            run.FontSize = 12;
                                            p.Inlines.Add(run);
                                            cell.Blocks.Add(p);
                                            headerRow.Cells.Add(cell);
                                        }
                                        rg.Rows.Add(headerRow);

                                        for (int rIdx = 1; rIdx < lines.Length; rIdx++) {
                                            string[] cells = lines[rIdx].Split(',');
                                            var row = new System.Windows.Documents.TableRow();
                                            System.Windows.Media.Color bgCol = (rIdx % 2 == 1) ? System.Windows.Media.Color.FromRgb(242, 245, 249) : System.Windows.Media.Color.FromRgb(255, 255, 255);
                                            var bgBrush = new System.Windows.Media.SolidColorBrush(bgCol);

                                            for (int cIdx = 0; cIdx < colCount; cIdx++) {
                                                string cellVal = cIdx < cells.Length ? cells[cIdx].Trim() : "";
                                                var cell = new System.Windows.Documents.TableCell();
                                                cell.BorderBrush = new System.Windows.Media.SolidColorBrush(System.Windows.Media.Color.FromRgb(180, 180, 180));
                                                cell.BorderThickness = new Thickness(0.5);
                                                cell.Padding = new Thickness(8, 6, 8, 6);
                                                cell.Background = bgBrush;

                                                var p = new System.Windows.Documents.Paragraph();
                                                p.TextAlignment = System.Windows.TextAlignment.Left;
                                                var run = new System.Windows.Documents.Run(cellVal);
                                                run.FontSize = 11;
                                                p.Inlines.Add(run);
                                                cell.Blocks.Add(p);
                                                row.Cells.Add(cell);
                                            }
                                            rg.Rows.Add(row);
                                        }

                                        table.RowGroups.Add(rg);

                                        parentCollection.InsertAfter(placeholder, table);
                                        parentCollection.Remove(placeholder);
                                    }
                                }
                            } catch (Exception ex) {
                                SendToAhk("EVENT|" + winId + "|" + ((FrameworkElement)ctrl).Name + "|PowerToolsError|" + BridgeUtil.LengthPrefix(ex.Message) + "\n");
                            }
                            break;
                        }
                        case "SetPageView": {
                            try {
                                string viewMode = (docVal ?? "").ToLower().Trim();
                                var containerEl = win.FindName(rtb.Name + "_Container") as FrameworkElement;
                                string currentTheme = (containerEl != null && containerEl.Tag is string) ? (string)containerEl.Tag : "Normal";
                                ApplyViewMode(rtb, viewMode, currentTheme, win);
                            } catch (Exception ex) {
                                LogLine("error", "Engine:Command", "SetPageView EXCEPTION: " + ex.ToString());
                            }
                            break;
                        }
                        case "UpdateSpacers": {
                            try {
                                string currentMode = "paper";
                                if (_docViewModes.ContainsKey(rtb.Name)) {
                                    currentMode = _docViewModes[rtb.Name];
                                }
                                if (currentMode == "paper") {
                                    var containerEl = win.FindName(rtb.Name + "_Container") as FrameworkElement;
                                    string thm = (containerEl != null && containerEl.Tag is string) ? (string)containerEl.Tag : "Normal";
                                    _InsertPageBreakSpacers(rtb, thm);
                                }
                                
                                // Also update flow document reader if active
                                string readerName = rtb.Name + "_PageReader";
                                FlowDocumentReader reader = win.FindName(readerName) as FlowDocumentReader;
                                if (reader != null && reader.Visibility == Visibility.Visible) {
                                    var containerEl = win.FindName(rtb.Name + "_Container") as FrameworkElement;
                                    string thm = (containerEl != null && containerEl.Tag is string) ? (string)containerEl.Tag : "Normal";
                                    StyleReaderVisuals(reader, thm, win);
                                }
                            } catch { }
                            break;
                        }
                        // ================================================================
                        // TABLE OPERATIONS
                        // ================================================================
                        case "InsertRowAbove":
                        case "InsertRowBelow": {
                            try {
                                var cell = FindTableCellAtCaret(rtb);
                                if (cell != null) {
                                    var row = cell.Parent as System.Windows.Documents.TableRow;
                                    var rg = row.Parent as System.Windows.Documents.TableRowGroup;
                                    if (row != null && rg != null) {
                                        int colCount = row.Cells.Count;
                                        var newRow = new System.Windows.Documents.TableRow();
                                        for (int c = 0; c < colCount; c++) {
                                            var newCell = new System.Windows.Documents.TableCell(new System.Windows.Documents.Paragraph());
                                            newCell.BorderBrush = cell.BorderBrush;
                                            newCell.BorderThickness = cell.BorderThickness;
                                            newCell.Padding = cell.Padding;
                                            newRow.Cells.Add(newCell);
                                        }
                                        int idx = rg.Rows.IndexOf(row);
                                        if (docCmd == "InsertRowAbove") {
                                            rg.Rows.Insert(idx, newRow);
                                        } else {
                                            rg.Rows.Insert(idx + 1, newRow);
                                        }
                                    }
                                }
                            } catch { }
                            break;
                        }
                        case "InsertColumnLeft":
                        case "InsertColumnRight": {
                            try {
                                var cell = FindTableCellAtCaret(rtb);
                                if (cell != null) {
                                    var row = cell.Parent as System.Windows.Documents.TableRow;
                                    var rg = row.Parent as System.Windows.Documents.TableRowGroup;
                                    var table = rg.Parent as System.Windows.Documents.Table;
                                    if (table != null) {
                                        int colIdx = row.Cells.IndexOf(cell);
                                        int insertIdx = docCmd == "InsertColumnLeft" ? colIdx : colIdx + 1;
                                        table.Columns.Add(new System.Windows.Documents.TableColumn { Width = new GridLength(1, GridUnitType.Star) });
                                        foreach (var trg in table.RowGroups) {
                                            foreach (var tr in trg.Rows) {
                                                var newCell = new System.Windows.Documents.TableCell(new System.Windows.Documents.Paragraph());
                                                newCell.BorderBrush = cell.BorderBrush;
                                                newCell.BorderThickness = cell.BorderThickness;
                                                newCell.Padding = cell.Padding;
                                                if (insertIdx <= tr.Cells.Count) {
                                                    tr.Cells.Insert(insertIdx, newCell);
                                                } else {
                                                    tr.Cells.Add(newCell);
                                                }
                                            }
                                        }
                                    }
                                }
                            } catch { }
                            break;
                        }
                        case "DeleteRow": {
                            try {
                                var cell = FindTableCellAtCaret(rtb);
                                if (cell != null) {
                                    var row = cell.Parent as System.Windows.Documents.TableRow;
                                    var rg = row.Parent as System.Windows.Documents.TableRowGroup;
                                    if (rg != null && rg.Rows.Count > 1) {
                                        rg.Rows.Remove(row);
                                    }
                                }
                            } catch { }
                            break;
                        }
                        case "DeleteColumn": {
                            try {
                                var cell = FindTableCellAtCaret(rtb);
                                if (cell != null) {
                                    var row = cell.Parent as System.Windows.Documents.TableRow;
                                    var rg = row.Parent as System.Windows.Documents.TableRowGroup;
                                    var table = rg.Parent as System.Windows.Documents.Table;
                                    if (table != null) {
                                        int colIdx = row.Cells.IndexOf(cell);
                                        if (row.Cells.Count > 1) {
                                            foreach (var trg in table.RowGroups) {
                                                foreach (var tr in trg.Rows) {
                                                    if (colIdx < tr.Cells.Count) {
                                                        tr.Cells.RemoveAt(colIdx);
                                                    }
                                                }
                                            }
                                            if (table.Columns.Count > 0) {
                                                table.Columns.RemoveAt(table.Columns.Count - 1);
                                            }
                                        }
                                    }
                                }
                            } catch { }
                            break;
                        }
                        case "CellBackground": {
                            try {
                                var cell = FindTableCellAtCaret(rtb);
                                if (cell != null) {
                                    var color = ShowColorPickerDialog(win);
                                    if (color.HasValue) {
                                        cell.Background = new System.Windows.Media.SolidColorBrush(color.Value);
                                    }
                                }
                            } catch { }
                            break;
                        }
                        case "TableBorders": {
                            try {
                                var cell = FindTableCellAtCaret(rtb);
                                if (cell != null) {
                                    var row = cell.Parent as System.Windows.Documents.TableRow;
                                    var rg = row.Parent as System.Windows.Documents.TableRowGroup;
                                    var table = rg.Parent as System.Windows.Documents.Table;
                                    if (table != null) {
                                        // Toggle between thick, thin, and no borders
                                        double currentThick = table.BorderThickness.Left;
                                        Thickness newBorder;
                                        if (currentThick >= 1.5) newBorder = new Thickness(0);
                                        else if (currentThick >= 0.5) newBorder = new Thickness(2);
                                        else newBorder = new Thickness(1);
                                        table.BorderThickness = newBorder;
                                        foreach (var trg in table.RowGroups) {
                                            foreach (var tr in trg.Rows) {
                                                foreach (var tc in tr.Cells) {
                                                    tc.BorderThickness = new Thickness(Math.Max(0.5, newBorder.Left * 0.5));
                                                }
                                            }
                                        }
                                    }
                                }
                            } catch { }
                            break;
                        }
                        case "MergeCells": {
                            try {
                                var cell = FindTableCellAtCaret(rtb);
                                if (cell != null) {
                                    int current = cell.ColumnSpan;
                                    cell.ColumnSpan = current + 1;
                                }
                            } catch { }
                            break;
                        }
                        case "SplitCell": {
                            try {
                                var cell = FindTableCellAtCaret(rtb);
                                if (cell != null && cell.ColumnSpan > 1) {
                                    cell.ColumnSpan = cell.ColumnSpan - 1;
                                }
                            } catch { }
                            break;
                        }
                        // ================================================================
                        // FORMATTING COMMANDS
                        // ================================================================
                        case "Superscript": {
                            try {
                                var sel = rtb.Selection;
                                if (!sel.IsEmpty) {
                                    var current = sel.GetPropertyValue(Inline.BaselineAlignmentProperty);
                                    if (current is BaselineAlignment && (BaselineAlignment)current == BaselineAlignment.Superscript)
                                        sel.ApplyPropertyValue(Inline.BaselineAlignmentProperty, BaselineAlignment.Baseline);
                                    else
                                        sel.ApplyPropertyValue(Inline.BaselineAlignmentProperty, BaselineAlignment.Superscript);
                                    sel.ApplyPropertyValue(TextElement.FontSizeProperty, 10.0);
                                }
                            } catch { }
                            break;
                        }
                        case "Subscript": {
                            try {
                                var sel = rtb.Selection;
                                if (!sel.IsEmpty) {
                                    var current = sel.GetPropertyValue(Inline.BaselineAlignmentProperty);
                                    if (current is BaselineAlignment && (BaselineAlignment)current == BaselineAlignment.Subscript)
                                        sel.ApplyPropertyValue(Inline.BaselineAlignmentProperty, BaselineAlignment.Baseline);
                                    else
                                        sel.ApplyPropertyValue(Inline.BaselineAlignmentProperty, BaselineAlignment.Subscript);
                                    sel.ApplyPropertyValue(TextElement.FontSizeProperty, 10.0);
                                }
                            } catch { }
                            break;
                        }
                        case "IncreaseFontSize": {
                            try {
                                var sel = rtb.Selection;
                                var sz = sel.GetPropertyValue(TextElement.FontSizeProperty);
                                double currentSize = (sz != DependencyProperty.UnsetValue) ? (double)sz : 14.0;
                                double[] sizes = { 8, 9, 10, 11, 12, 14, 16, 18, 20, 24, 28, 36, 48, 72 };
                                double newSize = 72;
                                for (int si = 0; si < sizes.Length; si++) {
                                    if (sizes[si] > currentSize) { newSize = sizes[si]; break; }
                                }
                                sel.ApplyPropertyValue(TextElement.FontSizeProperty, newSize);
                            } catch { }
                            break;
                        }
                        case "DecreaseFontSize": {
                            try {
                                var sel = rtb.Selection;
                                var sz = sel.GetPropertyValue(TextElement.FontSizeProperty);
                                double currentSize = (sz != DependencyProperty.UnsetValue) ? (double)sz : 14.0;
                                double[] sizes = { 8, 9, 10, 11, 12, 14, 16, 18, 20, 24, 28, 36, 48, 72 };
                                double newSize = 8;
                                for (int si = sizes.Length - 1; si >= 0; si--) {
                                    if (sizes[si] < currentSize) { newSize = sizes[si]; break; }
                                }
                                sel.ApplyPropertyValue(TextElement.FontSizeProperty, newSize);
                            } catch { }
                            break;
                        }
                        case "TextColor": {
                            try {
                                var color = ShowColorPickerDialog(win);
                                if (color.HasValue) {
                                    rtb.Selection.ApplyPropertyValue(TextElement.ForegroundProperty,
                                        new System.Windows.Media.SolidColorBrush(color.Value));
                                }
                            } catch { }
                            break;
                        }
                        case "Highlight": {
                            try {
                                var color = ShowColorPickerDialog(win);
                                if (color.HasValue) {
                                    rtb.Selection.ApplyPropertyValue(TextElement.BackgroundProperty,
                                        new System.Windows.Media.SolidColorBrush(color.Value));
                                }
                            } catch { }
                            break;
                        }
                        case "ClearFormatting": {
                            try {
                                var sel = rtb.Selection;
                                sel.ApplyPropertyValue(TextElement.FontSizeProperty, 14.0);
                                sel.ApplyPropertyValue(TextElement.FontWeightProperty, FontWeights.Normal);
                                sel.ApplyPropertyValue(TextElement.FontStyleProperty, FontStyles.Normal);
                                sel.ApplyPropertyValue(Inline.TextDecorationsProperty, null);
                                sel.ApplyPropertyValue(TextElement.ForegroundProperty, System.Windows.Media.Brushes.Black);
                                sel.ApplyPropertyValue(TextElement.BackgroundProperty, System.Windows.Media.Brushes.Transparent);
                                sel.ApplyPropertyValue(Inline.BaselineAlignmentProperty, BaselineAlignment.Baseline);
                            } catch { }
                            break;
                        }
                        // ================================================================
                        // SPELL CHECK COMMANDS
                        // ================================================================
                        case "LoadDictionary": {
                            try {
                                var dlg = new Microsoft.Win32.OpenFileDialog();
                                dlg.Title = "Select Dictionary File (.dic / .lex)";
                                dlg.Filter = "Dictionary Files (*.dic;*.lex)|*.dic;*.lex|All Files|*.*";
                                if (dlg.ShowDialog(win) == true) {
                                    string dictPath = dlg.FileName;
                                    try {
                                        Uri dictUri = new Uri(dictPath);
                                        if (!rtb.SpellCheck.CustomDictionaries.Contains(dictUri)) {
                                            rtb.SpellCheck.CustomDictionaries.Add(dictUri);
                                        }
                                    } catch { }
                                    SendSpellCheckInfo(rtb, winId, ((FrameworkElement)ctrl).Name);
                                }
                            } catch { }
                            break;
                        }
                        case "AddDictionary": {
                            try {
                                string dictPath = docVal;
                                if (!string.IsNullOrEmpty(dictPath)) {
                                    Uri dictUri = new Uri(dictPath);
                                    if (!rtb.SpellCheck.CustomDictionaries.Contains(dictUri)) {
                                        rtb.SpellCheck.CustomDictionaries.Add(dictUri);
                                    }
                                    SendSpellCheckInfo(rtb, winId, ((FrameworkElement)ctrl).Name);
                                }
                            } catch { }
                            break;
                        }
                        case "SpellCheckOff": {
                            try {
                                rtb.SpellCheck.IsEnabled = false;
                                SendSpellCheckInfo(rtb, winId, ((FrameworkElement)ctrl).Name);
                            } catch { }
                            break;
                        }
                        case "SpellCheck": {
                            try {
                                string scAction = (docVal ?? "").ToLower().Trim();
                                if (scAction == "on") {
                                    rtb.SpellCheck.IsEnabled = true;
                                } else if (scAction == "off") {
                                    rtb.SpellCheck.IsEnabled = false;
                                } else if (scAction == "toggle") {
                                    rtb.SpellCheck.IsEnabled = !rtb.SpellCheck.IsEnabled;
                                } else if (scAction.StartsWith("setlang:")) {
                                    string langTag = scAction.Substring(8);
                                    _spellCheckLangs[rtb.Name] = langTag;
                                    string langToApply = langTag;
                                    if (langTag == "auto") {
                                        langToApply = DetectLanguage(rtb);
                                    }
                                    var xmlLang = System.Windows.Markup.XmlLanguage.GetLanguage(langToApply);
                                    rtb.Language = xmlLang;
                                    if (rtb.Document != null) {
                                        rtb.Document.Language = xmlLang;
                                    }
                                    bool wasEnabled = rtb.SpellCheck.IsEnabled;
                                    rtb.SpellCheck.IsEnabled = false;
                                    rtb.SpellCheck.IsEnabled = wasEnabled;
                                }
                                SendSpellCheckInfo(rtb, winId, ((FrameworkElement)ctrl).Name);
                            } catch { }
                            break;
                        }
                        case "QuerySpellCheck": {
                            try {
                                SendSpellCheckInfo(rtb, winId, ((FrameworkElement)ctrl).Name);
                            } catch { }
                            break;
                        }
                    }
                }
#endif
                else if (parts[1] == "StartPositionTimer" && ctrl is MediaElement)
                {
                    // Handle all position tracking and seeking in C# to avoid IPC feedback loops
                    var me = (MediaElement)ctrl;
                    string sliderName = parts.Length > 2 ? parts[2] : "";
                    if (!string.IsNullOrEmpty(sliderName))
                    {
                        var slider = win.FindName(sliderName) as Slider;
                        if (slider != null)
                        {
                            bool isSeeking = false;

                            // Detect user drag start/end via Thumb routed events
                            slider.AddHandler(Thumb.DragStartedEvent, new DragStartedEventHandler((ds, de) =>
                            {
                                isSeeking = true;
                            }));
                            slider.AddHandler(Thumb.DragCompletedEvent, new DragCompletedEventHandler((dc, dce) =>
                            {
                                me.Position = TimeSpan.FromSeconds(slider.Value);
                                isSeeking = false;
                            }));

                            // Also handle click-on-track seeking
                            slider.PreviewMouseLeftButtonUp += (mu, mue) =>
                            {
                                if (!isSeeking)
                                {
                                    me.Position = TimeSpan.FromSeconds(slider.Value);
                                }
                            };

                            // Timer syncs slider position (only when user isn't seeking)
                            var posTimer = new System.Windows.Threading.DispatcherTimer { Interval = TimeSpan.FromMilliseconds(250) };
                            posTimer.Tick += (s, e) =>
                            {
                                if (me.NaturalDuration.HasTimeSpan && !isSeeking)
                                {
                                    slider.Maximum = me.NaturalDuration.TimeSpan.TotalSeconds;
                                    slider.Value = me.Position.TotalSeconds;
                                }
                            };
                            posTimer.Start();
                        }
                    }
                }
                else if (parts[1] == "CaptionCaret" && ctrl is TextBox)
                {
                    var input = (TextBox)ctrl;
                    var coords = parts[2].Split(',');
                    var culture = System.Globalization.CultureInfo.InvariantCulture;
                    input.UpdateLayout();
                    var point = new Point(double.Parse(coords[0], culture), double.Parse(coords[1], culture));
                    int at = input.GetCharacterIndexFromPoint(point, true);
                    input.CaretIndex = at < 0 ? input.Text.Length : at;
                }
                else if (parts[1] == "CaptionPose" && ctrl is FrameworkElement)
                {
                    // The selection and the inline editor share an image-pixel origin and pivot.
                    var target = (FrameworkElement)ctrl;
                    var fields = parts[2].Split(',');
                    var culture = System.Globalization.CultureInfo.InvariantCulture;
                    double x = double.Parse(fields[0], culture), y = double.Parse(fields[1], culture);
                    double w = double.Parse(fields[2], culture), h = double.Parse(fields[3], culture);
                    double angle = double.Parse(fields[4], culture);
                    Canvas.SetLeft(target, x);
                    Canvas.SetTop(target, y);
                    // During corner drags reuse the original bitmap until the new font size is committed.
                    if (fields.Length == 6)
                    {
                        double scale = double.Parse(fields[5], culture);
                        var matrix = System.Windows.Media.Matrix.Identity;
                        matrix.Scale(scale, scale);
                        matrix.RotateAt(angle, w/2, h/2);
                        target.RenderTransform = new MatrixTransform(matrix);
                    }
                    else
                        target.RenderTransform = new RotateTransform(angle, w/2, h/2);
                    var input = target as TextBox;
                    if (input != null)
                    {
                        input.FontSize = double.Parse(fields[5], culture);
                        input.Width = w;
                        input.Height = h;
                        var color = (System.Windows.Media.Color)System.Windows.Media.ColorConverter.ConvertFromString("#" + fields[6].Trim(' ', '#'));
                        input.Foreground = new SolidColorBrush(color);
                        input.CaretBrush = input.Foreground;
                    }
                }
                else if (parts[1] == "SetPosition" && ctrl is UIElement)
                {
                    var coords = parts[2].Split(',');
                    if (coords.Length >= 2)
                    {
                        Canvas.SetLeft((UIElement)ctrl, double.Parse(coords[0], System.Globalization.CultureInfo.InvariantCulture));
                        Canvas.SetTop((UIElement)ctrl, double.Parse(coords[1], System.Globalization.CultureInfo.InvariantCulture));
                    }
                }
                else if (parts[1] == "IsOpen" && ctrl is System.Windows.Controls.ContextMenu)
                {
                    // 用最稳的 IsOpen 打开 ContextMenu（Placement=MousePoint）。仅对 MG_CM 打诊断日志：
                    // 挂一次性 Opened 事件，记录菜单实际左上角屏幕坐标，与右键点对比出真实偏移。
                    var cmm = (System.Windows.Controls.ContextMenu)ctrl;
                    bool open = parts.Length >= 3 && (parts[2] == "True" || parts[2] == "true" || parts[2] == "1");
                    if (open)
                        FixMenuDropAlignment(); // 确保向右弹（系统偏好可能已把该字段重置回 true）
                    // 手动打开的菜单脱离窗口资源树，每次打开都从当前窗口同步弹层画刷。
                    if (open && cmm.Uid == "RmtTreeMenu")
                    {
                        foreach (string key in new[] { "DropdownBg", "InputStroke", "ControlBorder", "TextMain", "TextSub", "Accent" })
                        {
                            var brush = win.TryFindResource(key) as Brush;
                            if (brush != null) cmm.Resources[key] = brush;
                        }
                    }
                    if (open && parts[0] == "MG_CM")
                    {
                        System.Windows.RoutedEventHandler[] oh = new System.Windows.RoutedEventHandler[1];
                        oh[0] = (os, oe) =>
                        {
                            try
                            {
                                cmm.Opened -= oh[0];
                                var mp = cmm.PointToScreen(new Point(0, 0)); // 菜单左上角(设备像素)
                                LogDebug("[CtxMenu] menuTopLeft(dev)=(" + mp.X.ToString("F1") + "," + mp.Y.ToString("F1")
                                    + ")  rightClick(dev)=(" + _ctxMenuClickDevX.ToString("F1") + "," + _ctxMenuClickDevY.ToString("F1")
                                    + ")  delta=(" + (mp.X - _ctxMenuClickDevX).ToString("F1") + "," + (mp.Y - _ctxMenuClickDevY).ToString("F1") + ")");
                            }
                            catch (Exception ex) { LogDebug("[CtxMenu] opened-log err: " + ex.Message); }
                        };
                        cmm.Opened += oh[0];
                    }
                    // 拖线指令菜单：关闭时清掉 Pending 临时连线（AHK 重开时可 SuppressTempClear）
                    if (parts[0] == "MG_DropCM")
                    {
                        if (open)
                        {
                            System.Windows.RoutedEventHandler[] ch = new System.Windows.RoutedEventHandler[1];
                            ch[0] = (cs, ce) =>
                            {
                                try { cmm.Closed -= ch[0]; } catch { }
                                if (suppressTempClearOnMenuClosed)
                                    return;
                                if (connectionDragPhase == ConnDragPendingMenu)
                                    CancelConnectionDrag(connectionDragCanvas, true);
                            };
                            try { cmm.Closed -= ch[0]; } catch { }
                            cmm.Closed += ch[0];
                            // 打开成功后解除抑制（若先关后开，Closed 已在抑制期跳过）
                            suppressTempClearOnMenuClosed = false;
                        }
                        else if (suppressTempClearOnMenuClosed)
                        {
                            // 仅关闭以重开：不挂清理
                        }
                    }
                    cmm.IsOpen = open;
                }
                else if (parts[1] == "SetCanvasMode" && ctrl is Canvas)
                {
                    canvasModes[parts[0]] = parts[2];
                }
                else if ((parts[1] == "Grid.Row" || parts[1] == "Grid.Column" || parts[1] == "Grid.ColumnSpan") && ctrl is UIElement)
                {
                    int value = int.Parse(parts[2], System.Globalization.CultureInfo.InvariantCulture);
                    if (parts[1] == "Grid.Row") Grid.SetRow((UIElement)ctrl, value);
                    else if (parts[1] == "Grid.Column") Grid.SetColumn((UIElement)ctrl, value);
                    else Grid.SetColumnSpan((UIElement)ctrl, value);
                }
                else if (parts[1] == "LevelHistogram" && ctrl is System.Windows.Shapes.Path)
                {
                    if (imageViewport != null)
                        imageViewport.DrawLevelHistogram((System.Windows.Shapes.Path)ctrl, parts[2]);
                }
                else if (parts[1] == "EnableImageViewport" && ctrl is ScrollViewer)
                {
                    EnableImageViewport((ScrollViewer)ctrl, parts.Length > 2 ? parts[2] : "");
                }
                else if (parts[1] == "PreserveImageView" && ctrl is ScrollViewer)
                {
                    if (imageViewport != null && imageViewport.Viewport == ctrl)
                    {
                        double x = 0, y = 0;
                        var origin = parts.Length > 2 ? parts[2].Split(',') : new string[0];
                        if (origin.Length == 2)
                        {
                            double.TryParse(origin[0], System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture, out x);
                            double.TryParse(origin[1], System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture, out y);
                        }
                        imageViewport.PreserveImageView(new Point(x, y));
                    }
                }
                else if (parts[1] == "FitImage" && ctrl is ScrollViewer)
                {
                    if (imageViewport != null && imageViewport.Viewport == ctrl) imageViewport.FitImage();
                }
                else if (parts[1] == "EnableZoomPan" && ctrl is Canvas)
                {
                    EnableCanvasZoomPan((Canvas)ctrl);
                }
                else if (parts[1] == "GetPasteMouse" && ctrl is Canvas)
                {
                    // AHK Ctrl+V 请求：与拖线同源 Mouse.GetPosition，回发 PasteAt
                    SendPasteAtFromCanvas((Canvas)ctrl);
                }
                else if (parts[1] == "ScreenToCanvas" && ctrl is Canvas && parts.Length >= 3)
                {
                    // AHK: MouseGetPos Screen → "sx,sy" → 画布坐标 → PasteAt
                    try
                    {
                        var sp = parts[2].Split(',');
                        if (sp.Length >= 2)
                        {
                            double sx = double.Parse(sp[0].Trim(), System.Globalization.CultureInfo.InvariantCulture);
                            double sy = double.Parse(sp[1].Trim(), System.Globalization.CultureInfo.InvariantCulture);
                            SendPasteAtFromCanvas((Canvas)ctrl, new Point(sx, sy));
                        }
                    }
                    catch { }
                }
                else if (parts[1] == "ZoomAll" && ctrl is Canvas)
                {
                    ZoomAllCanvas((Canvas)ctrl);
                }
                else if (parts[1] == "Zoom" && ctrl is Canvas)
                {
                    ZoomCanvas((Canvas)ctrl, double.Parse(parts[2], System.Globalization.CultureInfo.InvariantCulture));
                }
                else if (parts[1] == "EnableDrag" && ctrl is FrameworkElement)
                {
                    EnableCanvasDrag((FrameworkElement)ctrl, parts[0], parts.Length > 2 ? parts[2] : "");
                }
                else if (parts[1] == "BeginStoryboard" && ctrl is FrameworkElement)
                {
                    var sb = ((FrameworkElement)ctrl).FindResource(parts[2]) as System.Windows.Media.Animation.Storyboard;
                    if (sb != null) sb.Begin((FrameworkElement)ctrl);
                }
                else if (parts[1] == "EnableListBoxDragDrop" && ctrl is ListBox)
                {
                    EnableListBoxDragDrop((ListBox)ctrl, parts[0]);
                }
                else if (parts[1] == "EnableListBoxDragSource" && ctrl is ListBox)
                {
                    string dragFormat = parts.Length > 2 ? parts[2] : "ListBoxItem";
                    EnableListBoxDragSource((ListBox)ctrl, parts[0], dragFormat);
                }
                else if (parts[1] == "EnableDragSource" && ctrl is UIElement)
                {
                    string dragFormat = parts.Length > 2 ? parts[2] : "DragItem";
                    EnableGenericDragSource((UIElement)ctrl, parts[0], dragFormat);
                }
                else if (parts[1] == "FitChatInput" && ctrl is Grid && parts.Length > 2)
                    FitChatInput((Grid)ctrl, parts[2]);
                else if (parts[1] == "EnableDropTarget" && ctrl is UIElement)
                {
                    string dropFormat = parts.Length > 2 ? parts[2] : "DragItem";
                    EnableGenericDropTarget((UIElement)ctrl, parts[0], dropFormat);
                }
                else if (parts[1] == "Close" && ctrl is Window)
                {
                    var ownerHwnd = new System.Windows.Interop.WindowInteropHelper((Window)ctrl).Owner;
                    if (ownerHwnd != IntPtr.Zero)
                    {
                        SetForegroundWindow(ownerHwnd);
                    }
                    win.Dispatcher.BeginInvoke(new Action(() => ((Window)ctrl).Close()));
                }
                else if (parts[0] == "MacroText" && parts[1] == "Text" && ctrl is System.Windows.Controls.TextBox)
                {
                    SetMacroText((System.Windows.Controls.TextBox)ctrl, parts[2].Replace("&#x26;", "&"));
                }
                else if (parts[1] == "AppendText" && ctrl is System.Windows.Controls.TextBox)
                {
                    // 追加走缓冲，帧末统一提交。同步执行时调用方的 SendMessage 需等待
                    // 文本变更与布局完成才返回，高频追加会阻塞整个消息循环。
                    var tb = (System.Windows.Controls.TextBox)ctrl;
                    var buf = tb.Tag as LogAppendBuf;
                    if (buf == null)
                    {
                        buf = new LogAppendBuf();
                        tb.Tag = buf;
                    }
                    buf.Sb.Append(parts[2]);
                    if (!buf.Scheduled)
                    {
                        buf.Scheduled = true;
                        win.Dispatcher.BeginInvoke(System.Windows.Threading.DispatcherPriority.Background,
                            new Action(delegate()
                            {
                                buf.Scheduled = false;
                                if (buf.Sb.Length == 0)
                                    return;
                                string all = buf.Sb.ToString();
                                buf.Sb.Length = 0;
                                try
                                {
                                    tb.AppendText(all);
                                    tb.ScrollToEnd();
                                }
                                catch { }
                            }));
                    }
                }
                else if (parts[1] == "ScrollToTop" && ctrl is System.Windows.Controls.ScrollViewer)
                {
                    ((System.Windows.Controls.ScrollViewer)ctrl).ScrollToTop();
                }
                else if (parts[1] == "ScrollToEnd")
                {
                    if (ctrl is System.Windows.Controls.TextBox)
                        ((System.Windows.Controls.TextBox)ctrl).ScrollToEnd();
                    else if (ctrl is System.Windows.Controls.ScrollViewer)
                        ((System.Windows.Controls.ScrollViewer)ctrl).ScrollToEnd();
                }
                else if (parts[1] == "ScrollToLine" && ctrl is System.Windows.Controls.TextBox)
                {
                    int ln;
                    if (int.TryParse(parts[2], out ln))
                        ((System.Windows.Controls.TextBox)ctrl).ScrollToLine(ln);
                }
                else if (parts[1] == "LineUp")
                {
                    if (ctrl is System.Windows.Controls.TextBox)
                        ((System.Windows.Controls.TextBox)ctrl).LineUp();
                    else if (ctrl is System.Windows.Controls.ScrollViewer)
                        ((System.Windows.Controls.ScrollViewer)ctrl).LineUp();
                }
                else if (parts[1] == "LineDown")
                {
                    if (ctrl is System.Windows.Controls.TextBox)
                        ((System.Windows.Controls.TextBox)ctrl).LineDown();
                    else if (ctrl is System.Windows.Controls.ScrollViewer)
                        ((System.Windows.Controls.ScrollViewer)ctrl).LineDown();
                }
                else if (parts[1] == "InsertText" && ctrl is System.Windows.Controls.TextBox)
                {
                    var tb = (System.Windows.Controls.TextBox)ctrl;
                    int idx = tb.CaretIndex;
                    string pre = tb.Text.Substring(0, idx);
                    string post = tb.Text.Substring(idx);
                    tb.Text = pre + parts[2] + post;
                    tb.CaretIndex = idx + parts[2].Length;
                }
                else if (parts[1] == "NativeOwner" && ctrl is Window)
                {
                    new System.Windows.Interop.WindowInteropHelper((Window)ctrl).Owner = new IntPtr(long.Parse(parts[2]));
                    InheritWindowIconAndTitle((Window)ctrl, parts[2]);
                }
                else if (parts[1] == "Focus" && ctrl is UIElement)
                {
                    if (initialMacroRows != null && parts[0]=="MacroTree" && RmtFirstFrame.IsPending(win)
                        && (parts[2]=="True" || parts[2]=="1") && true.Equals(win.Resources["RmtMacroEditor"]))
                        openingTreeFocus = ctrl as ListBox;
                    else if (parts[2].ToLower() == "true" || parts[2] == "1") ((UIElement)ctrl).Focus();
                    else System.Windows.Input.Keyboard.ClearFocus();
                }
                else if (parts[1] == "BringIntoView" && ctrl is FrameworkElement)
                {
                    if (!RevealMacroCard((FrameworkElement)ctrl, null))
                        ((FrameworkElement)ctrl).BringIntoView();
                }
                else if (parts[1] == "Invoke" && ctrl is System.Windows.Controls.Primitives.ButtonBase)
                {
                    if (ctrl is System.Windows.Controls.Primitives.ToggleButton)
                    {
                        var tPeer = new System.Windows.Automation.Peers.ToggleButtonAutomationPeer((System.Windows.Controls.Primitives.ToggleButton)ctrl);
                        var toggleProv = tPeer.GetPattern(System.Windows.Automation.Peers.PatternInterface.Toggle) as System.Windows.Automation.Provider.IToggleProvider;
                        if (toggleProv != null) toggleProv.Toggle();
                    }
                    else if (ctrl is System.Windows.Controls.Button)
                    {
                        var peer = new System.Windows.Automation.Peers.ButtonAutomationPeer((System.Windows.Controls.Button)ctrl);
                        var invokeProv = peer.GetPattern(System.Windows.Automation.Peers.PatternInterface.Invoke) as System.Windows.Automation.Provider.IInvokeProvider;
                        if (invokeProv != null) invokeProv.Invoke();
                    }
                }
                else if (parts[1] == "TrapScroll" && ctrl is ScrollViewer)
                {
                    var sv = (ScrollViewer)ctrl;
                    System.Windows.Input.MouseWheelEventHandler handler = (s, e) =>
                    {
                        sv.ScrollToVerticalOffset(sv.VerticalOffset - e.Delta / 3.0);
                        e.Handled = true;
                    };
                    sv.PreviewMouseWheel -= handler;
                    sv.PreviewMouseWheel += handler;
                    sv.MouseWheel -= handler;
                    sv.MouseWheel += handler;
                }
                else if (parts[1].StartsWith("Effect.") && ctrl is UIElement)
                {
                    // Navigate through the Effect property to set sub-properties on ShaderEffect objects.
                    // e.g. "MyBorder|Effect.BlurRadius|0.5" => get MyBorder.Effect, then set .BlurRadius = 0.5
                    var effect = ((UIElement)ctrl).Effect;
                    LogLine("debug", "Engine:Command", "Effect ctrl=" + parts[0] + " type=" + ctrl.GetType().Name + " effect=" + (effect != null ? effect.GetType().FullName : "NULL") + " prop=" + parts[1] + " val=" + parts[2]);
                    if (effect != null)
                    {
                        string subPropName = parts[1].Substring(7); // strip "Effect."
                        var subProp = effect.GetType().GetProperty(subPropName);
                        if (subProp != null)
                        {
                            object val = null;
                            string pt = subProp.PropertyType.Name;
                            if (pt == "Brush") val = new System.Windows.Media.BrushConverter().ConvertFromString(parts[2]);
                            else if (pt == "Color") val = System.Windows.Media.ColorConverter.ConvertFromString(parts[2]);
                            else if (pt == "Point")
                            {
                                string[] coords = parts[2].Split(',');
                                if (coords.Length == 2)
                                    val = new Point(double.Parse(coords[0], System.Globalization.CultureInfo.InvariantCulture), double.Parse(coords[1], System.Globalization.CultureInfo.InvariantCulture));
                                else
                                    val = System.Windows.Point.Parse(parts[2]);
                            }
                            else if (subProp.PropertyType.IsEnum) val = Enum.Parse(subProp.PropertyType, parts[2], true);
                            else if (pt == "Double") val = double.Parse(parts[2], System.Globalization.CultureInfo.InvariantCulture);
                            else if (pt == "Boolean") val = Convert.ToBoolean(parts[2]);
                            else val = Convert.ChangeType(parts[2], subProp.PropertyType);
                            subProp.SetValue(effect, val, null);
                        }
                        else
                        {
                            LogLine("warn", "Engine:Command", "Effect property '" + subPropName + "' NOT FOUND on " + effect.GetType().Name);
                        }
                    }
                }
                else if (parts[1] == "Overlay" && parts.Length > 2)
                {
                    // 窗口内锚定浮层：把 ctrl（面板自身）贴到 parts[2] 指定控件的上沿。
                    // 位置由引擎在布局变化时持续重算，AHK 侧只在切换目标与显隐时发一条。
                    AttachAnchoredPanel(ctrl as System.Windows.FrameworkElement, parts[2]);
                }
                else
                {
                    // 整体替换前清空缓冲：待追加的行尚未消费，不清会拼接到新内容之后。
                    if (parts[1] == "Text")
                    {
                        var tbClear = ctrl as System.Windows.Controls.TextBox;
                        if (tbClear != null)
                        {
                            var bufClear = tbClear.Tag as LogAppendBuf;
                            if (bufClear != null)
                                bufClear.Sb.Length = 0;
                        }
                    }
                    var prop = ctrl.GetType().GetProperty(parts[1]);
                    if (prop != null)
                    {
                        object val = null;
                        string pt = prop.PropertyType.Name;
                        if (pt == "Brush") val = new System.Windows.Media.BrushConverter().ConvertFromString(parts[2]);
                        else if (pt == "Color") val = System.Windows.Media.ColorConverter.ConvertFromString(parts[2]);
                        else if (pt == "FontFamily") val = new System.Windows.Media.FontFamily(parts[2]);
                        else if (pt == "Cursor") val = parts[2] == "Rotate" ? GetRotateCursor() : new System.Windows.Input.CursorConverter().ConvertFromInvariantString(parts[2]);
                        else if (pt == "Point")
                        {
                            string[] coords = parts[2].Split(',');
                            if (coords.Length == 2)
                            {
                                val = new Point(
                                    double.Parse(coords[0], System.Globalization.CultureInfo.InvariantCulture),
                                    double.Parse(coords[1], System.Globalization.CultureInfo.InvariantCulture)
                                );
                            }
                            else
                            {
                                val = System.Windows.Point.Parse(parts[2]);
                            }
                        }
                        else if (prop.PropertyType.IsEnum) val = Enum.Parse(prop.PropertyType, parts[2], true);
                        else if (pt == "Double") val = double.Parse(parts[2], System.Globalization.CultureInfo.InvariantCulture);
                        else if (pt == "Boolean" || pt == "Nullable`1") val = Convert.ToBoolean(parts[2]);
                        else if (pt == "Thickness") val = new System.Windows.ThicknessConverter().ConvertFromString(parts[2]);
                        else if (pt == "CornerRadius") val = new System.Windows.CornerRadiusConverter().ConvertFromString(parts[2]);
                        else if (pt == "ImageSource")
                        {
                            if (string.IsNullOrWhiteSpace(parts[2]))
                            {
                                val = null;
                            }
                            else if (parts[2].StartsWith("HICON:"))
                            {
                                IntPtr hIcon = new IntPtr(long.Parse(parts[2].Substring(6)));
                                val = System.Windows.Interop.Imaging.CreateBitmapSourceFromHIcon(hIcon, System.Windows.Int32Rect.Empty, System.Windows.Media.Imaging.BitmapSizeOptions.FromEmptyOptions());
                            }
                            else if (parts[2].StartsWith("HBITMAP:"))
                            {
                                IntPtr hBmp = new IntPtr(long.Parse(parts[2].Substring(8)));
                                val = System.Windows.Interop.Imaging.CreateBitmapSourceFromHBitmap(hBmp, IntPtr.Zero, System.Windows.Int32Rect.Empty, System.Windows.Media.Imaging.BitmapSizeOptions.FromEmptyOptions());
                            }
                            else
                            {
                                // File URIs need the same eager, uncached load as native paths.
                                Uri imageUri;
                                if (Uri.TryCreate(parts[2], UriKind.Absolute, out imageUri) && imageUri.IsFile
                                    && System.IO.File.Exists(imageUri.LocalPath))
                                {
                                    try
                                    {
                                        var bi = new System.Windows.Media.Imaging.BitmapImage();
                                        bi.BeginInit();
                                        bi.CacheOption = System.Windows.Media.Imaging.BitmapCacheOption.OnLoad;
                                        bi.CreateOptions = System.Windows.Media.Imaging.BitmapCreateOptions.IgnoreImageCache;
                                        bi.UriSource = imageUri;
                                        bi.EndInit();
                                        bi.Freeze();
                                        val = bi;
                                    }
                                    catch
                                    {
                                        val = new System.Windows.Media.ImageSourceConverter().ConvertFromString(parts[2]);
                                    }
                                }
                                else
                                {
                                    val = new System.Windows.Media.ImageSourceConverter().ConvertFromString(parts[2]);
                                }
                            }
                        }
                        else if (pt == "GridLength") val = new System.Windows.GridLengthConverter().ConvertFromString(parts[2]);
                        else if (pt == "Object" || pt == "String") val = parts[2];
                        else if (pt == "Uri") val = new Uri(parts[2], UriKind.RelativeOrAbsolute);
                        else if (pt == "Rect") val = System.Windows.Rect.Parse(parts[2]);
                        else if (pt == "Geometry") val = System.Windows.Media.Geometry.Parse(parts[2]);
                        else val = Convert.ChangeType(parts[2], prop.PropertyType);
                        prop.SetValue(ctrl, val, null);
                        // AHK 收起临时拖线时同步复位拖线状态机
                        if (parts[1] == "Visibility" && ctrl == tempConnection && val is Visibility
                            && (Visibility)val == Visibility.Collapsed)
                        {
                            connectionSourcePort = null;
                            connectionDragCanvas = null;
                            connectionDragPhase = ConnDragIdle;
                        }
                    }
                }
            }
        }
    }

    static double TitleChromeFontSize(Window owner, double themeSize)
    {
        return themeSize + 2;
    }

    static void ApplyTitleBarNode(DependencyObject node, double themeSize)
    {
        var glyph = node as FrameworkElement;
        string glyphTag = glyph == null ? null : glyph.Tag as string;
        if (glyphTag != null && glyphTag.StartsWith("RmtTitleChromeGlyph:", StringComparison.Ordinal))
        {
            double ratio;
            if (double.TryParse(glyphTag.Substring("RmtTitleChromeGlyph:".Length),
                System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture, out ratio))
                glyph.Width = glyph.Height = TitleChromeFontSize(Window.GetWindow(glyph), themeSize) * ratio;
            return;
        }
        TextBlock tb = node as TextBlock;
        if (tb != null)
        {
            string fam = tb.FontFamily != null ? tb.FontFamily.Source : "";
            if (fam.IndexOf("Segoe Fluent") < 0 && fam.IndexOf("MDL2") < 0)
            {
                // 指令与宏指令编辑器共用标题字号，主题切换后仍保持一致。
                tb.FontSize = themeSize + 2;
                tb.FontWeight = FontWeights.Bold;
            }
            else
            {
                tb.Margin = new Thickness(0);
                tb.Padding = new Thickness(0);
                tb.VerticalAlignment = VerticalAlignment.Center;
                tb.HorizontalAlignment = HorizontalAlignment.Center;
                try
                {
                    Window owner = Window.GetWindow(tb);
                    if (owner != null)
                    {
                        if (tb.Name == "TitleIconGlyph")
                            tb.FontSize = (owner.FindName("MacroEditorTitle") != null || owner.FindName("CmdEditorTitle") != null) ? 20 : 14;
                        else
                            tb.FontSize = TitleChromeFontSize(owner, themeSize);
                    }
                }

                catch { }
            }
            return;
        }
        Button btn = node as Button;
        if (btn == null)
            return;
        btn.FontSize = TitleChromeFontSize(Window.GetWindow(btn), themeSize);
        if (string.IsNullOrEmpty(btn.Name))
            return;
        if (btn.Name != "BtnClosePanel" && btn.Name != "BtnClose" && btn.Name != "BtnWinClose"
            && btn.Name != "BtnClosePicker"
            && btn.Name != "BtnMinimize" && btn.Name != "BtnMaximize" && btn.Name != "BtnPin")
            return;
        double barH = 30;
        double closeW = 46;
        try
        {
            Window owner = Window.GetWindow(btn);
            if (owner != null)
            {
                if (owner.FindName("CmdEditorTitle") != null || owner.FindName("MacroEditorTitle") != null)
                {
                    barH = 38;
                    closeW = 46;
                }
            }
        }
        catch { }
        btn.Width = (btn.Name == "BtnClosePanel" || btn.Name == "BtnClose") ? closeW : 46;
        btn.Height = barH;
        btn.MinWidth = btn.Width;
        btn.MinHeight = barH;
        btn.Padding = new Thickness(0);
        btn.Margin = new Thickness(0);
        btn.VerticalAlignment = VerticalAlignment.Stretch;
        btn.Background = System.Windows.Media.Brushes.Transparent;
        if ((btn.Parent as Grid) != null)
            btn.HorizontalAlignment = HorizontalAlignment.Right;
        try
        {
            Window owner = Window.GetWindow(btn);
            if (owner != null)
            {
                bool isClose = btn.Name == "BtnClosePanel" || btn.Name == "BtnClose" || btn.Name == "BtnWinClose"
                    || btn.Name == "BtnClosePicker";
                string styleKey = isClose ? "TitleBarCloseButton" : "TitleBarChromeButton";
                System.Windows.Style chromeStyle = owner.TryFindResource(styleKey) as System.Windows.Style;
                if (chromeStyle == null)
                    chromeStyle = owner.TryFindResource("TitleBarCloseButton") as System.Windows.Style;
                if (chromeStyle != null)
                    btn.Style = chromeStyle;
            }
        }
        catch { }
        try
        {
            btn.ApplyTemplate();
            System.Windows.Controls.Border bd = BridgeUtil.FindVisualChild<System.Windows.Controls.Border>(btn);
            if (bd != null)
            {
                bd.ClearValue(FrameworkElement.WidthProperty);
                bd.ClearValue(FrameworkElement.HeightProperty);
                bd.ClearValue(FrameworkElement.MinWidthProperty);
                bd.ClearValue(FrameworkElement.MinHeightProperty);
                bd.HorizontalAlignment = HorizontalAlignment.Stretch;
                bd.VerticalAlignment = VerticalAlignment.Stretch;
                if (btn.Name == "BtnMinimize" || btn.Name == "BtnMaximize" || btn.Name == "BtnPin")
                    bd.CornerRadius = new CornerRadius(0);
            }
            ContentPresenter cp = BridgeUtil.FindVisualChild<ContentPresenter>(btn);
            if (cp != null)
                cp.Margin = new Thickness(0);
        }
        catch { }
    }

    static bool IsUIMacroCustomFont(DependencyObject node)
    {
        FrameworkElement fe = node as FrameworkElement;
        return fe != null && fe.Tag != null && fe.Tag.ToString() == "UIMacroCustomFont";
    }

    static bool IsTitleChromeNamed(DependencyObject node)
    {
        FrameworkElement fe = node as FrameworkElement;
        if (fe != null && !string.IsNullOrEmpty(fe.Name) && fe.Name.EndsWith("Glyph"))
            return true;
        Button btn = node as Button;
        if (btn == null || string.IsNullOrEmpty(btn.Name))
            return false;
        return btn.Name == "BtnClosePanel" || btn.Name == "BtnClose" || btn.Name == "BtnWinClose"
            || btn.Name == "BtnClosePicker"
            || btn.Name == "BtnMinimize" || btn.Name == "BtnMaximize" || btn.Name == "BtnPin"
            || btn.Name == "BtnCmdPointEdit" || btn.Name == "BtnCmdPreview"
            || btn.Name == "BtnCmdF1" || btn.Name == "BtnCmdF2" || btn.Name == "BtnCmdF3"
            || btn.Name == "BtnCmdTargeter" || btn.Name == "BtnCmdPlay"
            || btn.Name == "BtnCmdHelp" || btn.Name == "BtnCmdVideo";
    }

    static bool IsInTitleBar(DependencyObject node, System.Collections.Generic.Dictionary<DependencyObject, bool> cache, int depth)
    {
        if (node == null || depth >= 40) return false;
        bool result;
        if (cache.TryGetValue(node, out result)) return result;
        var fe = node as FrameworkElement;
        result = (fe != null && (fe.Name == "DragArea" || fe.Name == "TitleBarRoot"))
            || (node is Button && IsTitleChromeNamed(node));
        if (!result)
        {
            var parent = LogicalTreeHelper.GetParent(node);
            if (parent == null && node is Visual) parent = VisualTreeHelper.GetParent(node);
            result = IsInTitleBar(parent, cache, depth + 1);
        }
        return cache[node] = result;
    }

    // 虚拟化后，屏幕外的分栏还没有可视树。先定位所属列表项，布局后再滚到具体指令。
    private bool RevealMacroCard(FrameworkElement card, ListBox expected)
    {
        if (card == null || !card.Name.StartsWith("CardBd_", StringComparison.Ordinal)) return false;
        var row = CardForName(card.Name);
        if (row != null && (expected == null || expected == row.List))
        {
            if (card.IsLoaded) card.BringIntoView();
            else
            {
                row.List.ScrollIntoView(row);
                row.List.Dispatcher.BeginInvoke(System.Windows.Threading.DispatcherPriority.Loaded,
                    new Action(() => { if (card.IsLoaded) card.BringIntoView(); }));
            }
            return true;
        }
        DependencyObject parent = card;
        while (parent != null && !(parent is ListBoxItem))
            parent = LogicalTreeHelper.GetParent(parent);
        var item = parent as ListBoxItem;
        if (item == null) return false;
        var list = LogicalTreeHelper.GetParent(item) as ListBox;
        if (list == null || (expected != null && list != expected) || !VirtualizingPanel.GetIsVirtualizing(list))
            return false;
        if (card.IsLoaded)
            card.BringIntoView();
        else
        {
            list.ScrollIntoView(item);
            list.Dispatcher.BeginInvoke(System.Windows.Threading.DispatcherPriority.Loaded, new Action(() =>
            {
                if (card.IsLoaded) card.BringIntoView();
            }));
        }
        return true;
    }

    private static FrameworkElement FindDescendantByTag(DependencyObject root, string tag)
    {
        if (root == null || string.IsNullOrEmpty(tag))
            return null;
        int n = VisualTreeHelper.GetChildrenCount(root);
        for (int i = 0; i < n; i++)
        {
            var child = VisualTreeHelper.GetChild(root, i);
            var fe = child as FrameworkElement;
            if (fe != null && fe.Tag != null && fe.Tag.ToString() == tag)
                return fe;
            var found = FindDescendantByTag(child, tag);
            if (found != null)
                return found;
        }
        return null;
    }

    // 固定 Height 的按钮/下拉/输入框随字号加高，避免文字被裁切；标题栏窄按钮（宽<=40 且未设高）不改。
    private static void FitControlHeightToFont(DependencyObject node, double fontSize)
    {
        FrameworkElement fe = node as FrameworkElement;
        if (fe == null)
            return;
        if ((node as Button) == null && (node as ComboBox) == null && (node as TextBox) == null)
            return;
        // 窄铬钮/方形图标钮（关闭、问号等）不要被字号适配拉高，否则会变成「宽比高低」且边框不均
        if ((node as Button) != null && !double.IsNaN(fe.Width) && fe.Width <= 46)
            return;
        string nm = fe.Name ?? "";
        if (nm == "BtnHelp" || nm == "BtnClosePanel" || nm == "BtnWinClose" || nm == "BtnClose" || nm == "BtnClosePicker")
            return;
        double need = Math.Ceiling(fontSize + 12);
        if (need < 26)
            need = 26;
        var hSrc = DependencyPropertyHelper.GetValueSource(fe, FrameworkElement.HeightProperty);
        if ((hSrc.BaseValueSource == BaseValueSource.Local || hSrc.BaseValueSource == BaseValueSource.Style)
            && !double.IsNaN(fe.Height) && fe.Height > 0 && fe.Height < need)
            fe.Height = need;
        var mSrc = DependencyPropertyHelper.GetValueSource(fe, FrameworkElement.MinHeightProperty);
        if ((mSrc.BaseValueSource == BaseValueSource.Local || mSrc.BaseValueSource == BaseValueSource.Style)
            && fe.MinHeight > 0 && fe.MinHeight < need)
            fe.MinHeight = need;
    }


}
