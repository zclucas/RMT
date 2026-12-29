// Shared optical alignment for Fluent/MDL2 font glyphs. Keep layout dimensions and font scaling intact.
using System;
using System.Globalization;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Data;
using System.Windows.Media;

internal static class FluentIconTypography
{
    internal const double GlyphScale = 1.10;
    private static bool _hooked;
    private static readonly DependencyProperty AppliedProperty = DependencyProperty.RegisterAttached(
        "Applied", typeof(bool), typeof(FluentIconTypography), new PropertyMetadata(false));

    internal static void EnsureLoadedHook()
    {
        if (_hooked) return;
        _hooked = true;
        EventManager.RegisterClassHandler(typeof(TextBlock), FrameworkElement.LoadedEvent,
            new RoutedEventHandler((sender, args) => Apply(sender as DependencyObject)));
        // Template text may inherit IsLoaded without receiving a separate Loaded broadcast.
        // Its first arranged size is the reliable point to install the glyph binding.
        EventManager.RegisterClassHandler(typeof(TextBlock), FrameworkElement.SizeChangedEvent,
            new SizeChangedEventHandler((sender, args) => Apply(sender as DependencyObject)));
    }

    internal static void Apply(DependencyObject node)
    {
        var text = node as TextBlock;
        if (text == null || (bool)text.GetValue(AppliedProperty) || !IsGlyph(text)) return;
        // Preserve controls that already animate or explicitly transform their glyphs.
        if (BindingOperations.IsDataBound(text, UIElement.RenderTransformProperty)
            || (text.RenderTransform != null && !text.RenderTransform.Value.IsIdentity)) return;
        text.SetValue(AppliedProperty, true);
        text.SetCurrentValue(FrameworkElement.VerticalAlignmentProperty, VerticalAlignment.Center);
        text.SetCurrentValue(UIElement.RenderTransformOriginProperty, new Point(0, 0));
        var label = FindLabel(text);
        var binding = new MultiBinding { Converter = new GlyphTransformConverter(text, label), Mode = BindingMode.OneWay };
        foreach (string property in new[] { "Text", "FontSize", "FontFamily", "FontStyle", "FontWeight", "FontStretch",
            "ActualWidth", "ActualHeight", "TextAlignment", "FlowDirection", "Padding", "LineHeight" })
            binding.Bindings.Add(new Binding(property) { Source = text, Mode = BindingMode.OneWay });
        if (label != null)
            foreach (string property in new[] { "FontSize", "ActualHeight", "Text", "FontFamily", "FontWeight" })
                binding.Bindings.Add(new Binding(property) { Source = label, Mode = BindingMode.OneWay });
        BindingOperations.SetBinding(text, UIElement.RenderTransformProperty, binding);
    }

    private static TextBlock FindLabel(TextBlock text)
    {
        FrameworkElement anchor = text;
        for (int depth = 0; depth < 2 && anchor != null; depth++)
        {
            var panel = anchor.Parent as Panel;
            if (panel == null) break;
            var stack = panel as StackPanel;
            if (panel.Children.Count <= 4 && (panel is Grid || (stack != null && stack.Orientation == Orientation.Horizontal)))
                foreach (UIElement child in panel.Children)
                {
                    var label = child as TextBlock;
                    if (label != null && label != text && !IsGlyph(label) && !string.IsNullOrEmpty(label.Text)
                        && label.VerticalAlignment == VerticalAlignment.Center
                        && (!(panel is Grid) || Grid.GetRow(label) == Grid.GetRow(anchor))) return label;
                }
            anchor = panel;
        }
        return null;
    }

    private static bool IsGlyph(TextBlock text)
    {
        string family = text.FontFamily == null ? "" : text.FontFamily.Source;
        if (family.IndexOf("Segoe Fluent", StringComparison.OrdinalIgnoreCase) < 0
            && family.IndexOf("MDL2", StringComparison.OrdinalIgnoreCase) < 0) return false;
        if (string.IsNullOrWhiteSpace(text.Text)) return false;
        foreach (char c in text.Text)
            if (!char.IsWhiteSpace(c) && (c < '\uE000' || c > '\uF8FF')) return false;
        return true;
    }

    private sealed class GlyphTransformConverter : IMultiValueConverter
    {
        private readonly TextBlock _glyph;
        private readonly TextBlock _label;
        internal GlyphTransformConverter(TextBlock glyph, TextBlock label)
        {
            _glyph = glyph;
            _label = label;
        }
        public object Convert(object[] values, Type targetType, object parameter, CultureInfo culture)
        {
            if (values.Length < 12) return Transform.Identity;
            foreach (object value in values)
                if (value == DependencyProperty.UnsetValue || value == null) return Transform.Identity;
            try
            {
                double width = (double)values[6], height = (double)values[7];
                if (width <= 0 || height <= 0) return Transform.Identity;
                var padding = (Thickness)values[10];
                var typeface = new Typeface((FontFamily)values[2], (FontStyle)values[3],
                    (FontWeight)values[4], (FontStretch)values[5]);
                double pixelsPerDip = VisualTreeHelper.GetDpi(_glyph).PixelsPerDip;
                var formatted = new FormattedText((string)values[0], culture ?? CultureInfo.CurrentUICulture,
                    (FlowDirection)values[9], typeface, (double)values[1], Brushes.Black, pixelsPerDip);
                formatted.MaxTextWidth = Math.Max(0.01, width - padding.Left - padding.Right);
                formatted.TextAlignment = (TextAlignment)values[8];
                double lineHeight = (double)values[11];
                if (!double.IsNaN(lineHeight) && lineHeight > 0) formatted.LineHeight = lineHeight;
                Rect ink = formatted.BuildGeometry(new Point(padding.Left, padding.Top)).Bounds;
                if (ink.IsEmpty) return Transform.Identity;
                double cx = ink.X + ink.Width / 2, cy = ink.Y + ink.Height / 2;
                var result = new TransformGroup();
                // Scale around the actual glyph, so its horizontal placement does not drift.
                result.Children.Add(new ScaleTransform(GlyphScale, GlyphScale, cx, cy));
                double targetY = height / 2;
                if (_label != null && _label.ActualHeight > 0 && _label.Visibility == Visibility.Visible)
                {
                    var labelFace = new Typeface(_label.FontFamily, _label.FontStyle, _label.FontWeight, _label.FontStretch);
                    var labelText = new FormattedText(_label.Text, culture ?? CultureInfo.CurrentUICulture,
                        _label.FlowDirection, labelFace, _label.FontSize, Brushes.Black, pixelsPerDip);
                    if (!double.IsNaN(_label.LineHeight)) labelText.LineHeight = _label.LineHeight;
                    Rect labelInk = labelText.BuildGeometry(new Point(0, _label.Padding.Top)).Bounds;
                    if (!labelInk.IsEmpty) targetY += labelInk.Y + labelInk.Height / 2 - _label.ActualHeight / 2;
                }
                result.Children.Add(new TranslateTransform(0, targetY - cy));
                result.Freeze();
                return result;
            }
            catch { return Transform.Identity; }
        }

        public object[] ConvertBack(object value, Type[] targetTypes, object parameter, CultureInfo culture)
        {
            throw new NotSupportedException();
        }
    }
}
