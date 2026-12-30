using Bubilator88.Windows;
using Xunit;

namespace Bubilator88.Windows.Tests;

public class PixelMathTests
{
    [Theory]
    [InlineData(0f, 0)]        // exact low end
    [InlineData(1f, 255)]      // exact high end
    [InlineData(0.5f, 128)]    // 0.5*255 + 0.5 = 128.0 → 128 (round to nearest)
    [InlineData(0.392156862f, 100)] // 100/255 round-trips back to 100
    public void ClampToByte_InRange_RoundsToNearest(float input, byte expected)
        => Assert.Equal(expected, PixelMath.ClampToByte(input));

    [Theory]
    [InlineData(-0.0001f)]
    [InlineData(-1f)]
    [InlineData(-100f)]
    public void ClampToByte_BelowZero_ClampsToZero(float input)
        => Assert.Equal(0, PixelMath.ClampToByte(input));

    [Theory]
    [InlineData(1.0001f)]
    [InlineData(2f)]
    [InlineData(100f)]
    public void ClampToByte_AboveOne_ClampsTo255(float input)
        => Assert.Equal(255, PixelMath.ClampToByte(input));

    [Fact]
    public void ContentRect_Aspect43_StretchesHeightBy1Point2()
    {
        // 1920x1080: 480 * scale <= 1080 and 640 * scale <= 1920 -> scale 2.25
        var (x, y, w, h) = PixelMath.ContentRect(1920, 1080, 640, 400, FullscreenScaling.Aspect43);
        Assert.Equal(1440f, w, 0.01f);
        Assert.Equal(1080f, h, 0.01f);
        Assert.Equal(240f, x, 0.01f);
        Assert.Equal(0f, y, 0.01f);
    }

    [Theory]
    [InlineData(40, 50, 100, 40, 50)]    // both fit
    [InlineData(30, 200, 100, 30, 70)]   // the short one keeps its width
    [InlineData(200, 30, 100, 70, 30)]
    [InlineData(200, 300, 100, 50, 50)]
    [InlineData(200, 300, 0, 0, 0)]
    public void ShareWidth_ShrinksOnlyWhatDoesNotFit(double a, double b, double room, double wa, double wb)
        => Assert.Equal((wa, wb), PixelMath.ShareWidth(a, b, room));

    [Fact]
    public void ContentRect_BoolOverload_MatchesFitAndInteger()
    {
        Assert.Equal(PixelMath.ContentRect(1920, 1080, 640, 400, FullscreenScaling.Fit),
                     PixelMath.ContentRect(1920, 1080, 640, 400, false));
        Assert.Equal(PixelMath.ContentRect(1920, 1080, 640, 400, FullscreenScaling.Integer),
                     PixelMath.ContentRect(1920, 1080, 640, 400, true));
    }
}
