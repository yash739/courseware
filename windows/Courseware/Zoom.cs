using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Windows.Foundation;

namespace Courseware.App;

/// Makes everything inside it larger or smaller: it lays its child out in less or more room, then scales it to fit the window.
public sealed class Zoomer : Panel
{
    public static readonly double[] Steps = [0.85, 1, 1.15, 1.3, 1.5];
    private readonly ScaleTransform scale = new();
    public double Amount { get; private set; } = 1;

    public Zoomer(UIElement child) => Children.Add(child);

    public void Set(double amount)
    {
        Amount = Math.Clamp(amount, Steps[0], Steps[^1]);
        scale.ScaleX = scale.ScaleY = Amount;
        InvalidateMeasure();
        InvalidateArrange();
    }
    public double Step(int by)
    {
        var at = Array.FindIndex(Steps, s => s >= Amount - 0.01);
        Set(Steps[Math.Clamp((at < 0 ? 1 : at) + by, 0, Steps.Length - 1)]);
        return Amount;
    }

    protected override Size MeasureOverride(Size available)
    {
        var inside = new Size(available.Width / Amount, available.Height / Amount);
        foreach (var child in Children) child.Measure(inside);
        var want = Children.Count > 0 ? Children[0].DesiredSize : default;
        return new Size(
            double.IsInfinity(available.Width) ? want.Width * Amount : available.Width,
            double.IsInfinity(available.Height) ? want.Height * Amount : available.Height);
    }
    protected override Size ArrangeOverride(Size final)
    {
        foreach (var child in Children)
        {
            child.RenderTransform = scale;
            child.Arrange(new Rect(0, 0, final.Width / Amount, final.Height / Amount));
        }
        return final;
    }
}
