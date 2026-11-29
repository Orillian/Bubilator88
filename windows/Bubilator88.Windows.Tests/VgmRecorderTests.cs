using System;
using System.IO;
using System.IO.Compression;
using Xunit;

namespace Bubilator88.Windows.Tests;

public sealed class VgmRecorderTests : IDisposable
{
    private readonly string _directory = Path.Combine(Path.GetTempPath(), "b88-vgm-" + Guid.NewGuid().ToString("N"));
    public void Dispose() { if (Directory.Exists(_directory)) Directory.Delete(_directory, recursive: true); }

    private static readonly DateTime Stamp = new(2026, 11, 29, 9, 5, 7);
    private static readonly byte[] Log = { 0x56, 0x67, 0x6D, 0x20, 1, 2, 3, 0x66 };

    [Fact]
    public void TakenNamesGetANumberedSuffix()
    {
        Directory.CreateDirectory(_directory);
        string first = VgmRecorder.UnusedPath(_directory, "Game", "vgz");
        Assert.Equal("Game.vgz", Path.GetFileName(first));
        File.WriteAllBytes(first, Array.Empty<byte>());
        string second = VgmRecorder.UnusedPath(_directory, "Game", "vgz");
        Assert.Equal("Game-1.vgz", Path.GetFileName(second));
        File.WriteAllBytes(second, Array.Empty<byte>());
        Assert.Equal("Game-2.vgz", Path.GetFileName(VgmRecorder.UnusedPath(_directory, "Game", "vgz")));
    }

    [Fact]
    public void GameNameIsKeptFromStart()
    {
        var recorder = new VgmRecorder();
        recorder.Start(_directory, "vgm", "ザナドゥ", "ザナドゥ", Stamp);
        Assert.True(recorder.IsRecording);
        Assert.Equal("ザナドゥ", recorder.GameName);
        Assert.Equal("ザナドゥ-2026-11-29-090507.vgm", Path.GetFileName(recorder.OutputPath));
    }

    [Theory]
    [InlineData("  Game  ", "Game")]
    [InlineData("a/b\\c:d*e?f\"g<h>i|j", "a_b_c_d_e_f_g_h_i_j")]
    [InlineData("tab\there", "tab_here")]
    [InlineData("", "Bubilator88")]
    [InlineData("   ", "Bubilator88")]
    [InlineData(null, "Bubilator88")]
    public void SanitizeMatchesMacOS(string? input, string expected)
        => Assert.Equal(expected, VgmRecorder.Sanitize(input));

    [Theory]
    [InlineData("vgm", "vgm")]
    [InlineData("vgz", "vgz")]
    [InlineData("wav", "vgz")]
    [InlineData(null, "vgz")]
    public void UnknownFormatsBecomeVgz(string? input, string expected)
        => Assert.Equal(expected, VgmRecorder.NormalizeFormat(input));

    [Fact]
    public void VgmIsWrittenAsIs()
    {
        var recorder = new VgmRecorder();
        recorder.Start(_directory, "vgm", "Game", "Game", Stamp);
        string? path = recorder.Finish(Log);
        Assert.False(recorder.IsRecording);
        Assert.Equal(recorder.OutputPath, path);
        Assert.Equal(Log, File.ReadAllBytes(path!));
    }

    [Fact]
    public void VgzIsGzipOfTheLog()
    {
        var recorder = new VgmRecorder();
        recorder.Start(_directory, "vgz", "Game", "Game", Stamp);
        string path = recorder.Finish(Log)!;
        Assert.EndsWith(".vgz", path);
        byte[] bytes = File.ReadAllBytes(path);
        Assert.Equal(new byte[] { 0x1F, 0x8B }, bytes[..2]);
        using var gzip = new GZipStream(new MemoryStream(bytes), CompressionMode.Decompress);
        using var output = new MemoryStream();
        gzip.CopyTo(output);
        Assert.Equal(Log, output.ToArray());
    }

    [Fact]
    public void NoLogWritesNoFile()
    {
        var recorder = new VgmRecorder();
        recorder.Start(_directory, "vgz", "Game", "Game", Stamp);
        Assert.Null(recorder.Finish(null));
        Assert.False(recorder.IsRecording);
        Assert.Empty(Directory.GetFiles(_directory));
    }

    [Fact]
    public void FinishWithoutStartDoesNothing()
        => Assert.Null(new VgmRecorder().Finish(Log));
}
