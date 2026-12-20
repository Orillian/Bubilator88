using System;
using System.IO;
using System.Linq;
using System.Text;
using Bubilator88.Windows;
using Xunit;

namespace Bubilator88.Windows.Tests;

/// <summary>Ports of the macOS LaunchRequestTests: both apps must accept the
/// same QUASI88-style command line.</summary>
public class LaunchRequestTests
{
    private const string Cwd = @"C:\cwd";

    private static LaunchRequest Parse(params string[] argv) => LaunchRequest.Parse(argv, Cwd);

    private static LaunchDiskSpec Spec(string path, int? index) => new(path, index);
    private static LaunchMount Mount(int drive, string path, int index) => new(drive, path, index);

    private static LaunchParseException ParseError(params string[] argv) =>
        Assert.Throws<LaunchParseException>(() => LaunchRequest.Parse(argv, Cwd));

    // MARK: - Syntax examples from QUASI88's manual (doc/manual.txt:44-71)
    // a.d88 and b.d88 hold one image; x.d88 and y.d88 hold several.

    [Fact]
    public void ManualSingleFile() =>
        Assert.Equal([Spec(@"D:\a.d88", null)], Parse(@"D:\a.d88").Disks);

    [Fact]
    public void ManualTwoFiles() =>
        Assert.Equal([Spec(@"D:\a.d88", null), Spec(@"D:\b.d88", null)], Parse(@"D:\a.d88", @"D:\b.d88").Disks);

    [Fact]
    public void ManualSingleMultiImageFile() =>
        Assert.Equal([Mount(0, @"D:\x.d88", 0), Mount(1, @"D:\x.d88", 1)],
            LaunchRequest.ResolveMounts(Parse(@"D:\x.d88").Disks, _ => 4));

    [Fact]
    public void ManualSingleImageFileLeavesDrive1Empty() =>
        Assert.Equal([Mount(0, @"D:\a.d88", 0)], LaunchRequest.ResolveMounts(Parse(@"D:\a.d88").Disks, _ => 1));

    [Fact]
    public void ManualSingleFileWithNumber()
    {
        var req = Parse(@"D:\x.d88", "3");
        Assert.Equal([Spec(@"D:\x.d88", 2)], req.Disks);
        Assert.Equal([Mount(0, @"D:\x.d88", 2)], LaunchRequest.ResolveMounts(req.Disks, _ => 4));
    }

    [Fact]
    public void ManualSingleFileWithTwoNumbers()
    {
        var req = Parse(@"D:\x.d88", "2", "4");
        Assert.Equal([Spec(@"D:\x.d88", 1), Spec(@"D:\x.d88", 3)], req.Disks);
        Assert.Equal([Mount(0, @"D:\x.d88", 1), Mount(1, @"D:\x.d88", 3)], LaunchRequest.ResolveMounts(req.Disks, _ => 4));
    }

    [Fact]
    public void ManualTwoMultiImageFiles() =>
        Assert.Equal([Mount(0, @"D:\x.d88", 0), Mount(1, @"D:\y.d88", 0)],
            LaunchRequest.ResolveMounts(Parse(@"D:\x.d88", @"D:\y.d88").Disks, _ => 4));

    [Fact]
    public void ManualNumberOnFirstFileOnly() =>
        Assert.Equal([Spec(@"D:\x.d88", 2), Spec(@"D:\y.d88", null)], Parse(@"D:\x.d88", "3", @"D:\y.d88").Disks);

    [Fact]
    public void ManualNumberOnSecondFileOnly() =>
        Assert.Equal([Spec(@"D:\x.d88", null), Spec(@"D:\y.d88", 2)], Parse(@"D:\x.d88", @"D:\y.d88", "3").Disks);

    [Fact]
    public void ManualNumbersOnBothFiles() =>
        Assert.Equal([Spec(@"D:\x.d88", 3), Spec(@"D:\y.d88", 1)], Parse(@"D:\x.d88", "4", @"D:\y.d88", "2").Disks);

    [Fact]
    public void ManualExtraFilesIgnored() =>
        Assert.Equal([Spec(@"D:\a.d88", null), Spec(@"D:\b.d88", null)],
            Parse(@"D:\a.d88", @"D:\b.d88", @"D:\c.d88").Disks);

    [Fact]
    public void SameFileTwiceAuto() =>
        Assert.Equal([Mount(0, @"D:\x.d88", 0), Mount(1, @"D:\x.d88", 1)],
            LaunchRequest.ResolveMounts(Parse(@"D:\x.d88", @"D:\x.d88").Disks, _ => 4));

    // MARK: - m3u / m3u8 playlists

    [Theory]
    [InlineData(@"D:\games.m3u")]
    [InlineData(@"D:\games.m3u8")]
    [InlineData(@"D:\GAMES.M3U")]
    public void PlaylistAlone(string path)
    {
        var req = Parse(path);
        Assert.Equal([Spec(path, null)], req.Disks);
        Assert.True(req.IsPlaylistLaunch);
    }

    [Fact]
    public void PlaylistWithEntryNumbers()
    {
        Assert.Equal([Spec(@"D:\g.m3u", 2)], Parse(@"D:\g.m3u", "3").Disks);
        Assert.Equal([Spec(@"D:\g.m3u", 1), Spec(@"D:\g.m3u", 3)], Parse(@"D:\g.m3u", "2", "4").Disks);
    }

    [Fact]
    public void PlaylistAutoAssignsTwoDrives()
    {
        var req = Parse(@"D:\g.m3u");
        Assert.Equal([Mount(0, @"D:\g.m3u", 0), Mount(1, @"D:\g.m3u", 1)], LaunchRequest.ResolveMounts(req.Disks, _ => 3));
        Assert.Equal([Mount(0, @"D:\g.m3u", 0)], LaunchRequest.ResolveMounts(req.Disks, _ => 1));
    }

    [Theory]
    [InlineData(@"D:\g.m3u", @"D:\a.d88")]
    [InlineData(@"D:\a.d88", @"D:\g.m3u")]
    [InlineData(@"D:\g.m3u", "2", @"D:\a.d88")]
    [InlineData(@"D:\a.d88", "2", @"D:\g.m3u8")]
    [InlineData(@"D:\a.d88", @"D:\b.d88", @"D:\g.m3u")]
    [InlineData(@"D:\g.m3u", @"D:\h.m3u8")]
    public void PlaylistMustBeAlone(params string[] argv) =>
        Assert.Equal(LaunchParseErrorKind.PlaylistMustBeAlone, ParseError(argv).Kind);

    [Fact]
    public void D88IsNotPlaylist()
    {
        Assert.False(Parse(@"D:\a.d88").IsPlaylistLaunch);
        Assert.False(Parse().IsPlaylistLaunch);
    }

    // MARK: - Options

    [Theory]
    [InlineData("-v2", (int)EmulatorBootMode.N88V2)]
    [InlineData("-v1h", (int)EmulatorBootMode.N88V1H)]
    [InlineData("-v1s", (int)EmulatorBootMode.N88V1S)]
    [InlineData("-n", (int)EmulatorBootMode.NBasic)]
    [InlineData("-V2", (int)EmulatorBootMode.N88V2)]
    [InlineData("-V1H", (int)EmulatorBootMode.N88V1H)]
    public void SystemOptions(string raw, int expected) =>
        Assert.Equal((EmulatorBootMode)expected, Parse(raw, @"D:\a.d88").System);

    [Theory]
    [InlineData("-4mhz", false)]
    [InlineData("-8mhz", true)]
    [InlineData("-8MHz", true)]
    public void ClockOptions(string raw, bool expected) =>
        Assert.Equal(expected, Parse(raw, @"D:\a.d88").Clock8MHz);

    [Fact]
    public void BootStrapOptions()
    {
        Assert.Equal(LaunchBootStrap.Rom, Parse("-romboot").BootStrap);
        Assert.Equal(LaunchBootStrap.Disk, Parse("-diskboot", @"D:\a.d88").BootStrap);
        Assert.Null(Parse(@"D:\a.d88").BootStrap);
    }

    [Theory]
    [InlineData("-24k", NativeApi.Monitor24kHz)]
    [InlineData("-15k", NativeApi.Monitor15kHz)]
    [InlineData("-15K", NativeApi.Monitor15kHz)]
    public void MonitorTypeOptions(string raw, int expected) =>
        Assert.Equal(expected, Parse(raw, @"D:\a.d88").MonitorType);

    [Theory]
    [InlineData("-mem_wait", true)]
    [InlineData("-mem_nowait", false)]
    [InlineData("-MEM_WAIT", true)]
    public void MemoryWaitDipOptions(string raw, bool expected) =>
        Assert.Equal(expected, Parse(raw, @"D:\a.d88").MemoryWaitDip);

    [Theory]
    [InlineData(true, "-pcg")]
    [InlineData(false, "-nopcg")]
    [InlineData(false, "-NOPCG")]
    [InlineData(false, "-pcg", "-nopcg")]
    public void PcgOptions(bool expected, params string[] raw) =>
        Assert.Equal(expected, Parse(raw.Append(@"D:\a.d88").ToArray()).PcgEnabled);

    [Theory]
    [InlineData(8, "-extram", "8")]
    [InlineData(1, "-extram", "1")]
    [InlineData(0, "-extram", "0")]
    [InlineData(8, "-EXTRAM", "8")]
    [InlineData(0, "-noextram")]
    [InlineData(0, "-extram", "8", "-noextram")]
    public void ExtRamOptions(int expected, params string[] raw)
    {
        var req = Parse(raw.Append(@"D:\a.d88").ToArray());
        Assert.Equal(expected, req.ExtRamCards);
        Assert.Equal([Spec(@"D:\a.d88", null)], req.Disks);
    }

    [Theory]
    [InlineData("2")]
    [InlineData("16")]
    [InlineData("-1")]
    [InlineData("x")]
    public void ExtRamRejectsOtherSizes(string value)
    {
        var error = ParseError("-extram", value, @"D:\a.d88");
        Assert.Equal(LaunchParseErrorKind.BadExtRam, error.Kind);
        Assert.Equal(value, error.Value);
    }

    [Fact]
    public void ExtRamNeedsAValue()
    {
        var error = ParseError(@"D:\a.d88", "-extram");
        Assert.Equal(LaunchParseErrorKind.BadExtRam, error.Kind);
        Assert.Null(error.Value);
    }

    [Fact]
    public void LastOptionWins()
    {
        var req = Parse("-v1s", "-v2", "-4mhz", "-8mhz", "-24k", "-15k", "-mem_nowait", "-mem_wait", @"D:\a.d88");
        Assert.Equal(EmulatorBootMode.N88V2, req.System);
        Assert.True(req.Clock8MHz);
        Assert.Equal(NativeApi.Monitor15kHz, req.MonitorType);
        Assert.True(req.MemoryWaitDip);
    }

    [Fact]
    public void OptionAfterFile()
    {
        var req = Parse(@"D:\x.d88", "2", "-v1h");
        Assert.Equal([Spec(@"D:\x.d88", 1)], req.Disks);
        Assert.Equal(EmulatorBootMode.N88V1H, req.System);
    }

    [Fact]
    public void NoOptionsMeansKeepSettings()
    {
        var req = Parse(@"D:\a.d88");
        Assert.Null(req.System);
        Assert.Null(req.Clock8MHz);
        Assert.Null(req.BootStrap);
        Assert.Null(req.MonitorType);
        Assert.Null(req.MemoryWaitDip);
        Assert.Null(req.ExtRamCards);
        Assert.Null(req.PcgEnabled);
    }

    [Fact]
    public void UnknownOption()
    {
        var error = ParseError("-sd2", @"D:\a.d88");
        Assert.Equal(LaunchParseErrorKind.UnknownOption, error.Kind);
        Assert.Equal("-sd2", error.Value);
    }

    [Fact]
    public void EmptyArgument() =>
        Assert.Equal(LaunchParseErrorKind.EmptyArgument, ParseError("").Kind);

    // MARK: - Image indices

    [Fact]
    public void ImageNumberRadix()
    {
        Assert.Equal([Spec(@"D:\x.d88", 3)], Parse(@"D:\x.d88", "0x4").Disks);
        Assert.Equal([Spec(@"D:\x.d88", 7)], Parse(@"D:\x.d88", "010").Disks);
    }

    [Theory]
    [InlineData(0)]
    [InlineData(-1)]
    [InlineData(33)]
    public void BadImageNumber(int n)
    {
        var error = ParseError(@"D:\x.d88", n.ToString());
        Assert.Equal(LaunchParseErrorKind.BadImageNumber, error.Kind);
        Assert.Equal(n.ToString(), error.Value);
    }

    [Fact]
    public void NonNumericArgIsFilename() =>
        Assert.Equal([Spec(@"D:\x.d88", null), Spec(@"C:\cwd\2abc", null)], Parse(@"D:\x.d88", "2abc").Disks);

    [Fact]
    public void InvalidOctalIsFilename() =>
        Assert.Equal([Spec(@"D:\x.d88", null), Spec(@"C:\cwd\08", null)], Parse(@"D:\x.d88", "08").Disks);

    // MARK: - Paths

    [Fact]
    public void RelativePathResolvedAgainstCwd()
    {
        Assert.Equal([Spec(@"C:\cwd\games\ys.d88", null)], Parse(@"games\ys.d88").Disks);
        Assert.Equal([Spec(@"C:\cwd\games\ys.d88", null)], Parse("games/ys.d88").Disks);
        Assert.Equal([Spec(@"C:\ys.d88", null)], Parse(@"..\ys.d88").Disks);
    }

    [Fact]
    public void TildeExpanded() =>
        Assert.Equal(Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), "ys.d88"),
            Parse("~/ys.d88").Disks[0].Path);

    // MARK: - Command line

    [Fact]
    public void CommandLineWithOnlyProgramNameIsNull() =>
        Assert.Null(LaunchRequest.FromCommandLine([@"C:\App\Bubilator88.exe"], Cwd));

    [Fact]
    public void CommandLineParsesArgv()
    {
        var req = LaunchRequest.FromCommandLine([@"C:\App\Bubilator88.exe", "-v2", @"games\ys.d88", "2"], Cwd);
        Assert.NotNull(req);
        Assert.Equal(EmulatorBootMode.N88V2, req.System);
        Assert.Equal([Spec(@"C:\cwd\games\ys.d88", 1)], req.Disks);
    }

    // MARK: - Help

    [Theory]
    [InlineData("-h")]
    [InlineData("-help")]
    [InlineData("--help")]
    [InlineData("-Help")]
    [InlineData("--HELP")]
    public void WantsHelpRecognizesFlag(string flag) =>
        Assert.True(LaunchRequest.WantsHelp([@"C:\App\Bubilator88.exe", flag]));

    [Fact]
    public void WantsHelpFalseWithoutFlag()
    {
        Assert.False(LaunchRequest.WantsHelp([@"C:\App\Bubilator88.exe", "-v2", @"D:\a.d88"]));
        Assert.False(LaunchRequest.WantsHelp([@"C:\App\Bubilator88.exe"]));
    }

    [Fact]
    public void WantsHelpAmongOtherArguments() =>
        Assert.True(LaunchRequest.WantsHelp([@"C:\App\Bubilator88.exe", "-v2", "--help", @"D:\a.d88"]));
}

public class M3UPlaylistTests
{
    [Fact]
    public void IsPlaylist()
    {
        Assert.True(M3UPlaylist.IsPlaylist(@"D:\games.m3u"));
        Assert.True(M3UPlaylist.IsPlaylist(@"D:\games.m3u8"));
        Assert.True(M3UPlaylist.IsPlaylist(@"D:\GAMES.M3U8"));
        Assert.False(M3UPlaylist.IsPlaylist(@"D:\games.d88"));
        Assert.False(M3UPlaylist.IsPlaylist(@"D:\m3u"));
    }

    [Fact]
    public void EntryParsing()
    {
        string text = "# Ys II disks\r\nDiskA.d88\r\n\r\n   DiskB.d88 \n/abs/DiskC.d88\nE:\\DiskD.d88\n# trailing comment";
        Assert.Equal(
            [@"C:\games\ys\DiskA.d88", @"C:\games\ys\DiskB.d88", @"C:\abs\DiskC.d88", @"E:\DiskD.d88"],
            M3UPlaylist.EntryPaths(text, @"C:\games\ys"));
    }

    [Fact]
    public void TildeEntry() =>
        Assert.Equal([Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), @"disks\a.d88")],
            M3UPlaylist.EntryPaths("~/disks/a.d88", @"C:\games"));

    [Fact]
    public void EmptyPlaylist() =>
        Assert.Empty(M3UPlaylist.EntryPaths("# comment only\n\n", @"C:\games"));

    [Fact]
    public void UnreadableFile() =>
        Assert.Null(M3UPlaylist.EntryPaths(@"C:\nonexistent\x.m3u"));

    [Theory]
    [InlineData(65001)]
    [InlineData(932)]
    public void ReadsBothEncodings(int codePage)
    {
        // Japanese file names are the norm for PC-88 disks, and an .m3u written
        // by another tool is often Shift-JIS.
        Encoding.RegisterProvider(CodePagesEncodingProvider.Instance);
        string dir = Path.Combine(Path.GetTempPath(), $"M3UPlaylistTests-{Guid.NewGuid()}");
        Directory.CreateDirectory(dir);
        try
        {
            string file = Path.Combine(dir, "プレイリスト.m3u");
            File.WriteAllBytes(file, Encoding.GetEncoding(codePage).GetBytes("# コメント\r\nイース A面.d88\r\nイース B面.d88\r\n"));
            var entries = M3UPlaylist.EntryPaths(file);
            Assert.NotNull(entries);
            Assert.Equal(["イース A面.d88", "イース B面.d88"], entries.Select(Path.GetFileName));
            Assert.All(entries, e => Assert.Equal(dir, Path.GetDirectoryName(e)));
        }
        finally
        {
            Directory.Delete(dir, recursive: true);
        }
    }
}
