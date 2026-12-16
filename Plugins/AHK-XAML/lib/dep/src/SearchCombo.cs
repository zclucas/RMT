using System;
using System.Collections.Generic;
using System.Linq;
using System.Text;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Documents;
using System.Windows.Input;
using System.Windows.Media;
using System.Windows.Threading;

// The native ComboBox owns selection. Only the popup sees the filtered view.
internal sealed class SearchCombo
{
    private static readonly DependencyProperty Instance = DependencyProperty.RegisterAttached(
        "Instance", typeof(SearchCombo), typeof(SearchCombo));
    private readonly ComboBox owner;
    private readonly TextBox input = new TextBox();
    private readonly TextBlock hint = new TextBlock { IsHitTestVisible = false, VerticalAlignment = VerticalAlignment.Center,
        Margin = new Thickness(10, 0, 5, 0), TextTrimming = TextTrimming.CharacterEllipsis };
    private readonly TextBlock status = new TextBlock { Margin = new Thickness(10, 5, 10, 5) };
    private readonly Button clear = new Button { Content = "\uE74D", FontFamily = new FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets"),
        Focusable = false, MinWidth = 0, Width = 30, Padding = new Thickness(0), Margin = new Thickness(4, 0, 0, 0) };
    private readonly Results list = new Results();
    private readonly HashSet<string> collapsed = new HashSet<string>();
    private List<Row> source = new List<Row>();
    private string empty;
    private bool resetting;

    private sealed class Row
    {
        public int Index;
        public string Label, Number, GroupId, Group, Detail, SearchText;
        public bool Header { get { return Index < 0; } }
        public string Display { get { return Number.Length == 0 ? Label : Number + ". " + Label; } }
    }

    // Dynamic graph nodes can inherit IsLoaded without a separate Loaded event.
    public static void OnSizeChanged(object sender, SizeChangedEventArgs e)
    {
        ComboBox combo = (ComboBox)sender;
        string tag = combo.Tag as string;
        if (tag != null && tag.StartsWith(Prefix, StringComparison.Ordinal))
        {
            try { SetItems(combo, tag.Substring(Prefix.Length)); }
            catch (FormatException) { combo.Tag = tag; }
        }
    }

    private const string Prefix = "SearchCombo:";

    public static void SetItems(ComboBox combo, string payload)
    {
        string tag = combo.Tag as string;
        if (tag != null && tag.StartsWith(Prefix, StringComparison.Ordinal)) combo.Tag = null;
        string[] lines = Encoding.UTF8.GetString(Convert.FromBase64String(payload)).Split('\n');
        if (lines[0].Split('\t').Length != 4) throw new FormatException("Invalid search options");
        var picker = (SearchCombo)combo.GetValue(Instance);
        if (picker == null)
        {
            picker = new SearchCombo(combo);
            combo.SetValue(Instance, picker);
        }
        picker.Replace(lines);
    }

    private void Replace(string[] lines)
    {
        string[] options = lines[0].Split('\t');
        var items = new List<Row>(lines.Length - 1);
        for (int i = 1; i < lines.Length; i++)
        {
            string[] fields = lines[i].Split('\t');
            if (fields.Length != 5) throw new FormatException("Invalid search item");
            items.Add(new Row { Index = i - 1, Label = fields[0], Number = fields[1], GroupId = fields[2].Length == 0 ? fields[3] : fields[2],
                Group = fields[3], Detail = fields[4], SearchText = fields[1] + " " + fields[0] + " " + fields[3] + " " + fields[4] });
        }
        owner.IsDropDownOpen = false;
        source = items;
        collapsed.Clear();
        hint.Text = options[1];
        System.Windows.Automation.AutomationProperties.SetName(input, hint.Text);
        clear.ToolTip = options[2];
        empty = options[3];
        // Detach the template's eager StackPanel before WPF generates native containers.
        owner.ApplyTemplate();
        AttachPanel();
        owner.ItemsSource = source.Select(r => r.Display).ToArray();
        int selected;
        owner.SelectedIndex = int.TryParse(options[0], out selected) && selected >= 0 && selected < source.Count ? selected : -1;
    }

    private SearchCombo(ComboBox combo)
    {
        owner = combo;
        owner.IsTextSearchEnabled = false;
        owner.DropDownOpened += Open;
        owner.DropDownClosed += delegate { list.ItemsSource = null; };
        input.SetResourceReference(FrameworkElement.StyleProperty, "RmtSingleLineTextBox");
        input.TextChanged += delegate { if (!resetting) { collapsed.Clear(); Filter(); } };
        input.PreviewKeyDown += Navigate;
        clear.SetResourceReference(FrameworkElement.StyleProperty, "IconButton");
        clear.Height = 30;
        clear.Click += delegate { input.Clear(); input.Focus(); };
        hint.SetResourceReference(TextBlock.ForegroundProperty, "TextSub");
        status.SetResourceReference(TextBlock.ForegroundProperty, "TextSub");
        list.SelectionChanged += delegate(object s, SelectionChangedEventArgs e) { e.Handled = true; };
        list.PreviewMouseLeftButtonDown += delegate(object s, MouseButtonEventArgs e) {
            var container = ItemsControl.ContainerFromElement(list, e.OriginalSource as DependencyObject) as ListBoxItem;
            if (container == null) return;
            e.Handled = true;
            Row row = list.ItemContainerGenerator.ItemFromContainer(container) as Row;
            if (row == null) return;
            if (!row.Header) Commit(row);
            else
            {
                if (!collapsed.Add(row.GroupId)) collapsed.Remove(row.GroupId);
                Filter(row.GroupId);
                input.Focus();
            }
        };
    }

    private Border AttachPanel()
    {
        Border border = owner.Template == null ? null : owner.Template.FindName("DropDownBorder", owner) as Border;
        if (border == null) return null;
        var native = border.Child as ScrollViewer;
        var host = native == null ? null : native.Content as Panel;
        if (host != null) host.IsItemsHost = false;
        if (list.Parent == null)
        {
            var panel = new DockPanel { LastChildFill = true };
            var bar = new DockPanel { Margin = new Thickness(6) };
            var search = new TextBlock { Text = "\uE721", FontFamily = new FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets"),
                VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(3, 0, 8, 0) };
            search.SetResourceReference(TextBlock.ForegroundProperty, "TextSub");
            bar.Children.Add(search);
            var field = new Grid();
            field.Children.Add(input);
            field.Children.Add(hint);
            DockPanel.SetDock(clear, Dock.Right);
            bar.Children.Add(clear);
            bar.Children.Add(field);
            DockPanel.SetDock(bar, Dock.Top);
            DockPanel.SetDock(status, Dock.Bottom);
            panel.Children.Add(bar);
            panel.Children.Add(status);
            panel.Children.Add(list);
            border.Child = panel;
        }
        else if (border.Child != list.Parent)
        {
            var panel = (DockPanel)list.Parent;
            var old = panel.Parent as Border;
            if (old != null) old.Child = null;
            border.Child = panel;
        }
        return border;
    }

    private void Open(object sender, EventArgs e)
    {
        Border border = AttachPanel();
        if (border == null) return;
        border.Width = Math.Max(owner.ActualWidth, 360);
        border.Height = border.MaxHeight = Math.Max(340, owner.FontSize * 24);
        border.SetResourceReference(Border.BackgroundProperty, "DropdownBg");
        input.FontSize = list.FontSize = hint.FontSize = clear.FontSize = owner.FontSize;
        status.FontSize = Math.Max(11, owner.FontSize - 1);
        resetting = true;
        input.Clear();
        resetting = false;
        collapsed.Clear();
        Filter();
        owner.Dispatcher.BeginInvoke(DispatcherPriority.Input, new Action(delegate {
            if (owner.IsDropDownOpen) Keyboard.Focus(input);
        }));
    }

    private void Filter(string toggled = null)
    {
        string text = input.Text.Trim();
        string[] terms = text.Split((char[])null, StringSplitOptions.RemoveEmptyEntries);
        hint.Visibility = input.Text.Length == 0 ? Visibility.Visible : Visibility.Collapsed;
        clear.Visibility = input.Text.Length == 0 ? Visibility.Collapsed : Visibility.Visible;

        var rows = new List<Row>();
        Row previous = list.SelectedItem as Row;
        Row selected = null, first = null;
        int matches = 0;
        Row header = null, anchor = null;
        int count = 0;
        foreach (Row row in source)
        {
            bool match = true;
            foreach (string term in terms)
            {
                if (row.SearchText.IndexOf(term, StringComparison.OrdinalIgnoreCase) < 0) { match = false; break; }
            }
            if (!match) continue;
            matches++;
            if (row.Group.Length > 0)
            {
                if (header == null || header.GroupId != row.GroupId)
                {
                    header = new Row { Index = -1, GroupId = row.GroupId, Label = row.Group,
                        Number = collapsed.Contains(row.GroupId) ? "\uE76C" : "\uE70D" };
                    if (row.GroupId == toggled) anchor = header;
                    rows.Add(header);
                    count = 0;
                }
                header.Detail = (++count).ToString();
                if (collapsed.Contains(row.GroupId)) continue;
            }
            else header = null;
            rows.Add(row);
            if (first == null) first = row;
            if (toggled != null ? row == previous :
                (text.Length == 0 ? row.Index == owner.SelectedIndex : row.Number == text))
                selected = row;
        }
        list.Terms = terms;
        list.ItemsSource = rows;
        // Collapsing the highlighted group must not let Enter commit a different item.
        list.SelectedItem = toggled == null ? (selected ?? first) : selected;
        // Keep the first heading visible when replacing a scrolled list.
        if (rows.Count > 0)
            list.ScrollIntoView(anchor ?? (selected != null && selected != first ? selected : rows[0]));
        status.Text = (matches == 0 ? empty + "    " : "") + matches + " / " + source.Count;
    }

    private void Navigate(object sender, KeyEventArgs e)
    {
        if (e.Key == Key.Escape || e.Key == Key.Tab)
        {
            owner.IsDropDownOpen = false;
            owner.Focus();
            e.Handled = e.Key == Key.Escape;
        }
        else if (e.Key == Key.Enter)
        {
            e.Handled = true;
            if (list.SelectedItem != null) Commit((Row)list.SelectedItem);
        }
        else if (e.Key == Key.Down || e.Key == Key.Up)
        {
            e.Handled = true;
            int step = e.Key == Key.Down ? 1 : -1;
            for (int i = list.SelectedIndex + step; i >= 0 && i < list.Items.Count; i += step)
            {
                if (((Row)list.Items[i]).Header) continue;
                list.SelectedIndex = i;
                list.ScrollIntoView(list.SelectedItem);
                break;
            }
        }
    }

    private void Commit(Row row)
    {
        owner.SelectedIndex = row.Index;
        owner.IsDropDownOpen = false;
        owner.Focus();
    }

    // Only materialize the visible rows, including group headers.
    private sealed class Results : ListBox
    {
        public string[] Terms;
        public Results()
        {
            BorderThickness = new Thickness(0);
            Background = Brushes.Transparent;
            Focusable = false;
            ScrollViewer.SetHorizontalScrollBarVisibility(this, ScrollBarVisibility.Disabled);
            ScrollViewer.SetCanContentScroll(this, true);
            VirtualizingStackPanel.SetIsVirtualizing(this, true);
            VirtualizingStackPanel.SetVirtualizationMode(this, VirtualizationMode.Recycling);
            SetResourceReference(ForegroundProperty, "TextMain");
        }

        protected override void PrepareContainerForItemOverride(DependencyObject element, object item)
        {
            base.PrepareContainerForItemOverride(element, item);
            var box = (ListBoxItem)element;
            var row = (Row)item;
            box.Focusable = false;
            box.Padding = new Thickness(6, 4, 6, 4);
            box.HorizontalContentAlignment = HorizontalAlignment.Stretch;
            box.ToolTip = row.Header ? row.Label : (row.Group + "\n" + row.Display + "    " + row.Detail).Trim();
            var panel = new DockPanel();
            if (row.Header) panel.SetResourceReference(Panel.BackgroundProperty, "ControlBg");
            var number = new TextBlock { MinWidth = row.Header ? 22 : 44,
                VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(0, 0, 6, 0) };
            if (row.Header)
            {
                number.FontFamily = new FontFamily("Segoe Fluent Icons, Segoe MDL2 Assets");
                number.Text = row.Number;
            }
            else
            {
                number.TextAlignment = TextAlignment.Right;
                Highlight(number, row.Number);
            }
            number.SetResourceReference(TextBlock.ForegroundProperty, "TextSub");
            panel.Children.Add(number);
            var detail = new TextBlock { Text = row.Detail, MaxWidth = 95, TextTrimming = TextTrimming.CharacterEllipsis,
                VerticalAlignment = VerticalAlignment.Center, Margin = new Thickness(6, 0, 0, 0) };
            detail.SetResourceReference(TextBlock.ForegroundProperty, "TextSub");
            DockPanel.SetDock(detail, Dock.Right);
            panel.Children.Add(detail);
            var label = new TextBlock { TextTrimming = TextTrimming.CharacterEllipsis,
                FontWeight = row.Header ? FontWeights.SemiBold : FontWeights.Normal };
            Highlight(label, row.Label);
            panel.Children.Add(label);
            box.Content = panel;
        }

        private void Highlight(TextBlock label, string text)
        {
            int pos = 0;
            while (pos < text.Length)
            {
                int start = text.Length, length = 0;
                foreach (string term in Terms)
                {
                    int at = text.IndexOf(term, pos, StringComparison.OrdinalIgnoreCase);
                    if (at >= 0 && at < start) { start = at; length = term.Length; }
                }
                if (start > pos) label.Inlines.Add(new Run(text.Substring(pos, start - pos)));
                if (length == 0) break;
                var run = new Run(text.Substring(start, length)) { FontWeight = FontWeights.Bold };
                run.SetResourceReference(TextElement.ForegroundProperty, "Accent");
                label.Inlines.Add(run);
                pos = start + length;
            }
        }
    }
}
