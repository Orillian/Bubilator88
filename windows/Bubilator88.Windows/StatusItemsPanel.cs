using System;
using System.Linq;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Windows.Foundation;

namespace Bubilator88.Windows;

/// <summary>
/// The left half of the status bar: items in a row, where the last two (the
/// drives) give up width when the row does not fit. A StackPanel would keep
/// their full width and push the last drive out of the window.
/// </summary>
public sealed partial class StatusItemsPanel : Panel
{
    private const double Spacing = 12;

    protected override Size MeasureOverride(Size availableSize)
    {
        var unbounded = new Size(double.PositiveInfinity, availableSize.Height);
        foreach (var child in Children) child.Measure(unbounded);

        int n = Children.Count;
        if (n >= 2 && RowWidth() > availableSize.Width)
        {
            UIElement first = Children[n - 2], second = Children[n - 1];
            double a = first.DesiredSize.Width, b = second.DesiredSize.Width;
            double room = Math.Max(0, availableSize.Width - (RowWidth() - a - b));
            var (wa, wb) = PixelMath.ShareWidth(a, b, room);
            first.Measure(new Size(wa, availableSize.Height));
            second.Measure(new Size(wb, availableSize.Height));
        }
        return new Size(RowWidth(), Children.Select(c => c.DesiredSize.Height).DefaultIfEmpty(0).Max());
    }

    protected override Size ArrangeOverride(Size finalSize)
    {
        double x = 0;
        foreach (var child in Children)
        {
            child.Arrange(new Rect(x, 0, child.DesiredSize.Width, finalSize.Height));
            x += child.DesiredSize.Width + Spacing;
        }
        return finalSize;
    }

    private double RowWidth()
        => Children.Sum(c => c.DesiredSize.Width) + Spacing * Math.Max(0, Children.Count - 1);
}
