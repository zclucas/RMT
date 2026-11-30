using System;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;

// Window geometry shared by dialog scaling and native resize handling.
internal static class RmtWindowGeometry
{
    [System.Runtime.InteropServices.StructLayout(System.Runtime.InteropServices.LayoutKind.Sequential)]
    private struct ClientRect { public int Left, Top, Right, Bottom; }
    [System.Runtime.InteropServices.DllImport("user32.dll")]
    private static extern bool GetClientRect(IntPtr hwnd, out ClientRect rect);
    internal static double WindowContentVisualScale(Window window)
    {
        if (window == null) return double.NaN;
        window.UpdateLayout();
        var hostBox = window.Content as Viewbox;
        var child = hostBox == null ? null : hostBox.Child as FrameworkElement;
        if (hostBox == null || child == null) return double.NaN;
        double hostW = hostBox.ActualWidth > 1 ? hostBox.ActualWidth : window.Width;
        double hostH = hostBox.ActualHeight > 1 ? hostBox.ActualHeight : window.Height;
        double designW = child.ActualWidth > 1 ? child.ActualWidth : child.Width;
        double designH = child.ActualHeight > 1 ? child.ActualHeight : child.Height;
        double scale = double.NaN;
        if (hostW > 1 && designW > 1) scale = hostW / designW;
        if (hostH > 1 && designH > 1)
        {
            double heightScale = hostH / designH;
            scale = double.IsNaN(scale) ? heightScale : Math.Min(scale, heightScale);
        }
        if (double.IsNaN(scale)) return scale;
        return Math.Max(0.2, Math.Min(4, scale));
    }

    internal static void GetWindowChromeInset(Window window, out double chromeW, out double chromeH)
    {
        chromeW = 0;
        chromeH = 0;
        if (window == null) return;
        // A uniform Viewbox can be narrower than the client area while tall temporary
        // content is height-limited. That empty space is not native window chrome.
        var source = PresentationSource.FromVisual(window);
        if (source == null || source.CompositionTarget == null) return;
        IntPtr hwnd = new System.Windows.Interop.WindowInteropHelper(window).Handle;
        ClientRect rect;
        if (hwnd == IntPtr.Zero || !GetClientRect(hwnd, out rect)) return;
        Matrix fromDevice = source.CompositionTarget.TransformFromDevice;
        double clientW = (rect.Right - rect.Left) * fromDevice.M11;
        double clientH = (rect.Bottom - rect.Top) * fromDevice.M22;
        if (window.ActualWidth > 1) chromeW = Math.Max(0, window.ActualWidth - clientW);
        if (window.ActualHeight > 1) chromeH = Math.Max(0, window.ActualHeight - clientH);
    }

    internal static void NormalizeWindowContentForResize(Window window, double visualScale = double.NaN, double chromeW = 0, double chromeH = 0, bool preserveAutoHeight = false)
    {
        if (window == null) return;
        window.UpdateLayout();
        var root = window.Content as FrameworkElement;
        if (root == null) return;
        // EngineHost wraps dialog roots in a uniform Viewbox so open-time fonts match the main
        // UI. Keep that host when the window changes the viewport: retarget the design surface to
        // the new window aspect at the current visual density so the title stays at the top
        // and extra width/height grows the window instead of letterboxing the chrome.
        var hostBox = root as Viewbox;
        if (hostBox != null && hostBox.Stretch == Stretch.Uniform
            && hostBox.StretchDirection == StretchDirection.Both
            && hostBox.Child is FrameworkElement)
        {
            RetargetViewboxDesignSize(window, hostBox, (FrameworkElement)hostBox.Child, visualScale, chromeW, chromeH, preserveAutoHeight);
            return;
        }
        root.SetCurrentValue(FrameworkElement.WidthProperty, double.NaN);
        root.SetCurrentValue(FrameworkElement.HeightProperty, double.NaN);
        root.HorizontalAlignment = HorizontalAlignment.Stretch;
        root.VerticalAlignment = VerticalAlignment.Stretch;
    }

    private static double AssignedWindowSize(Window window, bool width)
    {
        if (window == null) return 0;
        var hostBox = window.Content as Viewbox;
        // Width/Height stay on restore bounds while maximized, which is what left
        // the Viewbox at the restored aspect and letterboxed the extra width.
        if (window.WindowState == WindowState.Maximized)
        {
            // Prefer the window's maximized size. Viewbox.ActualWidth can still be restore-sized.
            double live = width ? window.ActualWidth : window.ActualHeight;
            if (live > 1) return live;
            double host = hostBox == null ? 0 : (width ? hostBox.ActualWidth : hostBox.ActualHeight);
            if (host > 1) return host;
        }
        double assigned = width ? window.Width : window.Height;
        if (!double.IsNaN(assigned) && assigned > 1)
        {
            // The native resize can complete after this layout pass. Resolve constraints
            // now rather than using either the unclamped request or the previous viewport.
            double minimum = width ? window.MinWidth : window.MinHeight;
            double maximum = width ? window.MaxWidth : window.MaxHeight;
            return Math.Max(minimum, Math.Min(maximum, assigned));
        }
        double actual = width ? window.ActualWidth : window.ActualHeight;
        if (actual > 1) return actual;
        if (hostBox == null) return 0;
        double fallback = width ? hostBox.ActualWidth : hostBox.ActualHeight;
        return fallback > 1 ? fallback : 0;
    }

    private static void RetargetViewboxDesignSize(Window window, Viewbox hostBox, FrameworkElement child, double visualScale, double chromeW, double chromeH, bool preserveAutoHeight)
    {
        if (window == null || hostBox == null || child == null) return;
        window.UpdateLayout();
        double viewportW;
        double viewportH;
        if (window.WindowState == WindowState.Maximized && window.ActualWidth > 1 && window.ActualHeight > 1)
        {
            viewportW = window.ActualWidth;
            viewportH = window.ActualHeight;
        }
        else
        {
            viewportW = AssignedWindowSize(window, true) - Math.Max(0, chromeW);
            viewportH = AssignedWindowSize(window, false) - Math.Max(0, chromeH);
            if (hostBox.ActualWidth > 1 && Math.Abs(hostBox.ActualWidth - viewportW) <= 2) viewportW = hostBox.ActualWidth;
            if (hostBox.ActualHeight > 1 && Math.Abs(hostBox.ActualHeight - viewportH) <= 2) viewportH = hostBox.ActualHeight;
        }
        if (viewportW <= 1 || viewportH <= 1) return;
        double scale = visualScale;
        if (double.IsNaN(scale) || scale <= 0)
        {
            scale = 1;
            double designW = child.ActualWidth > 1 ? child.ActualWidth : child.Width;
            double designH = child.ActualHeight > 1 ? child.ActualHeight : child.Height;
            if (designW > 1 && designH > 1 && hostBox.ActualWidth > 1 && hostBox.ActualHeight > 1)
                scale = Math.Min(hostBox.ActualWidth / designW, hostBox.ActualHeight / designH);
            else if (designW > 1)
                scale = viewportW / designW;
        }
        if (scale < 0.2) scale = 0.2;
        if (scale > 4) scale = 4;
        Thickness margin = child.Margin;
        double innerW = viewportW / scale - margin.Left - margin.Right;
        double innerH = viewportH / scale - margin.Top - margin.Bottom;
        if (innerW < 1) innerW = 1;
        if (innerH < 1) innerH = 1;
        // Local XAML Width/Height on the dialog root would ignore SetCurrentValue and keep the
        // original aspect, which is what pushed the title off the top and added side margins.
        child.SetValue(FrameworkElement.WidthProperty, innerW);
        // Auto-height dialogs must remeasure when fields are shown or hidden.
        if (!preserveAutoHeight || !double.IsNaN(child.Height))
            child.SetValue(FrameworkElement.HeightProperty, innerH);
        child.HorizontalAlignment = HorizontalAlignment.Stretch;
        child.VerticalAlignment = VerticalAlignment.Stretch;
        hostBox.HorizontalAlignment = HorizontalAlignment.Stretch;
        hostBox.VerticalAlignment = VerticalAlignment.Stretch;
        hostBox.UpdateLayout();
    }

}
