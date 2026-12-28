using Xunit;

namespace Bubilator88.Windows.Tests;

public sealed class CoreVersionTests
{
    private const string Manifest = """{"core_revision": "83b7ffe", "core_version": "1.20.4", "images": {}}""";

    [Theory]
    [InlineData("")]
    [InlineData(null)]
    public void PinnedBuild_ReportsTheManifestVersion(string? localBuild)
        => Assert.Equal("1.20.4", CoreVersion.Resolve(localBuild, Manifest));

    [Fact]
    public void LocalCore_WinsOverThePin()
        => Assert.Equal("f1100bb", CoreVersion.Resolve("f1100bb", Manifest));

    [Theory]
    [InlineData(null)]
    [InlineData("")]
    [InlineData("{}")]
    [InlineData("[]")]
    [InlineData("""{"core_version": 1}""")]
    public void MissingOrBrokenManifest_ReportsNothing(string? manifest)
        => Assert.Null(CoreVersion.Resolve(null, manifest));

    [Fact]
    public void EmbeddedManifest_NamesAVersion()
        => Assert.False(string.IsNullOrEmpty(CoreVersion.Current));
}
