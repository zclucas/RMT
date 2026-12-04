using System;
using System.Globalization;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Data;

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
        if (trigger != null && editor != null && trigger.Visibility == Visibility.Visible && !BindingOperations.IsDataBound(grid.ColumnDefinitions[2], ColumnDefinition.WidthProperty))
        {
            var fit = new MultiBinding { Converter = new RemarkConverter(grid.ColumnDefinitions[2].Width.Value), Mode = BindingMode.OneWay };
            fit.Bindings.Add(new Binding("ActualWidth") { Source = outer });
            fit.Bindings.Add(new Binding("ActualWidth") { Source = trigger });
            fit.Bindings.Add(new Binding("ActualWidth") { Source = editor });
            fit.Bindings.Add(new Binding("Width") { Source = grid.ColumnDefinitions[5] });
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
            double middle = trigger + editor + ((GridLength)values[3]).Value + (double)values[4];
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
