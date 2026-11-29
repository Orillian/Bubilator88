using System;
using System.Buffers.Binary;
using System.IO;
using System.IO.Compression;
using Xunit;

namespace Bubilator88.Windows.Tests;

public sealed class RecorderTests : IDisposable
{
    private readonly string _directory = Path.Combine(Path.GetTempPath(), "b88-rec-" + Guid.NewGuid().ToString("N"));
    public void Dispose() { if (Directory.Exists(_directory)) Directory.Delete(_directory, recursive: true); }

    private static readonly DateTime Stamp = new(2026, 11, 29, 9, 5, 7);
    private static readonly byte[] Log = { 0x56, 0x67, 0x6D, 0x20, 1, 2, 3, 0x66 };

    // MARK: - File naming

    [Fact]
    public void TakenNamesGetANumberedSuffix()
    {
        Directory.CreateDirectory(_directory);
        string first = RecordingFiles.UnusedPath(_directory, "Game", "vgz");
        Assert.Equal("Game.vgz", Path.GetFileName(first));
        File.WriteAllBytes(first, Array.Empty<byte>());
        string second = RecordingFiles.UnusedPath(_directory, "Game", "vgz");
        Assert.Equal("Game-1.vgz", Path.GetFileName(second));
        File.WriteAllBytes(second, Array.Empty<byte>());
        Assert.Equal("Game-2.vgz", Path.GetFileName(RecordingFiles.UnusedPath(_directory, "Game", "vgz")));
    }

    [Fact]
    public void ReservedNamesCountAsTaken()
    {
        Directory.CreateDirectory(_directory);
        var reserved = new System.Collections.Generic.HashSet<string>(StringComparer.OrdinalIgnoreCase)
            { Path.Combine(_directory, "Game.m4a") };
        Assert.Equal("Game-1.m4a", Path.GetFileName(RecordingFiles.UnusedPath(_directory, "Game", "m4a", reserved)));
        Assert.Equal("Game-2026-11-29-090507-1.m4a", Path.GetFileName(RecordingFiles.NewPath(
            _directory, "Game", Stamp, "m4a",
            new System.Collections.Generic.HashSet<string> { Path.Combine(_directory, "Game-2026-11-29-090507.m4a") })));
    }

    [Fact]
    public async System.Threading.Tasks.Task AnUnreachableSaveFolderLeavesTheWavInPlace()
    {
        string wav = ToneWav();
        // A file where the folder should be: neither the encode nor the move can go there.
        Directory.CreateDirectory(_directory);
        string blocker = Path.Combine(_directory, "blocked");
        File.WriteAllBytes(blocker, Array.Empty<byte>());
        var outcome = await AudioEncoder.FinishAsync(wav, Path.Combine(blocker, "Game.mp3"), "mp3");
        Assert.True(outcome.InTempFolder);
        Assert.Equal(wav, outcome.Path);
        Assert.True(File.Exists(wav));
    }

    [Theory]
    [InlineData("  Game  ", "Game")]
    [InlineData("a/b\\c:d*e?f\"g<h>i|j", "a_b_c_d_e_f_g_h_i_j")]
    [InlineData("tab\there", "tab_here")]
    [InlineData("", "Bubilator88")]
    [InlineData("   ", "Bubilator88")]
    [InlineData(null, "Bubilator88")]
    public void SanitizeMatchesMacOS(string? input, string expected)
        => Assert.Equal(expected, RecordingFiles.Sanitize(input));

    [Theory]
    [InlineData("wav", "wav")]
    [InlineData("vgm", "vgm")]
    [InlineData("vgz", "vgz")]
    [InlineData("flac", "flac")]
    [InlineData("aac", "aac")]
    [InlineData("mp3", "mp3")]
    [InlineData("alac", "wav")]
    [InlineData(null, "wav")]
    public void UnknownFormatsBecomeWav(string? input, string expected)
        => Assert.Equal(expected, RecordingFiles.NormalizeFormat(input));

    [Theory]
    [InlineData("wav", "wav", false)]
    [InlineData("flac", "flac", true)]
    [InlineData("aac", "m4a", true)]
    [InlineData("mp3", "mp3", true)]
    [InlineData("vgz", "vgz", false)]
    public void ExtensionAndEncoding(string format, string extension, bool encoded)
    {
        Assert.Equal(extension, RecordingFiles.Extension(format));
        Assert.Equal(encoded, RecordingFiles.IsEncoded(format));
    }

    // MARK: - VGM

    [Fact]
    public void GameNameIsKeptFromStart()
    {
        var recorder = new VgmRecorder();
        recorder.Start(_directory, "vgm", "ザナドゥ", "ザナドゥ", Stamp);
        Assert.True(recorder.IsRecording);
        Assert.Equal("ザナドゥ", recorder.GameName);
        Assert.Equal("ザナドゥ-2026-11-29-090507.vgm", Path.GetFileName(recorder.OutputPath));
    }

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
    public void VgmFinishWithoutStartDoesNothing()
        => Assert.Null(new VgmRecorder().Finish(Log));

    // MARK: - WAV

    [Fact]
    public void WavHoldsTheSamplesAs16BitStereoPcm()
    {
        var recorder = new WavRecorder();
        recorder.Start(_directory, "", Stamp);
        Assert.Equal("Bubilator88-2026-11-29-090507.wav", Path.GetFileName(recorder.OutputPath));
        recorder.Write(new[] { 0f, 1f, -1f, 0.5f });
        recorder.Write(new[] { 2f, -2f });               // clamped
        string path = recorder.Finish()!;
        Assert.False(recorder.IsRecording);

        byte[] f = File.ReadAllBytes(path);
        Assert.Equal(44 + 12, f.Length);
        Assert.Equal("RIFF"u8.ToArray(), f[..4]);
        Assert.Equal((uint)(f.Length - 8), BinaryPrimitives.ReadUInt32LittleEndian(f.AsSpan(4)));
        Assert.Equal("WAVE"u8.ToArray(), f[8..12]);
        Assert.Equal(1, BinaryPrimitives.ReadUInt16LittleEndian(f.AsSpan(20)));       // PCM
        Assert.Equal(2, BinaryPrimitives.ReadUInt16LittleEndian(f.AsSpan(22)));       // stereo
        Assert.Equal(44100u, BinaryPrimitives.ReadUInt32LittleEndian(f.AsSpan(24)));
        Assert.Equal(16, BinaryPrimitives.ReadUInt16LittleEndian(f.AsSpan(34)));
        Assert.Equal("data"u8.ToArray(), f[36..40]);
        Assert.Equal(12u, BinaryPrimitives.ReadUInt32LittleEndian(f.AsSpan(40)));

        short Sample(int i) => BinaryPrimitives.ReadInt16LittleEndian(f.AsSpan(44 + i * 2));
        Assert.Equal(new short[] { 0, 32767, -32767, 16384, 32767, -32767 },
            new[] { Sample(0), Sample(1), Sample(2), Sample(3), Sample(4), Sample(5) });
    }

    [Fact]
    public void WavIgnoresSamplesOutsideASession()
    {
        var recorder = new WavRecorder();
        recorder.Write(new[] { 0.1f, 0.2f });
        Assert.Null(recorder.Finish());
        recorder.Start(_directory, "Game", Stamp);
        string path = recorder.Finish()!;
        recorder.Write(new[] { 0.1f, 0.2f });
        Assert.Equal(44, new FileInfo(path).Length);
    }

    // MARK: - Encoded formats

    /// <summary>A second of a 440 Hz tone recorded through <see cref="WavRecorder"/>.</summary>
    private string ToneWav()
    {
        var recorder = new WavRecorder();
        string path = Path.Combine(_directory, "tmp", "tone.wav");
        recorder.StartFile(path);
        var samples = new float[WavRecorder.SampleRate * 2];
        for (int i = 0; i < samples.Length; i++)
            samples[i] = 0.5f * MathF.Sin(2 * MathF.PI * 440 * (i / 2) / WavRecorder.SampleRate);
        recorder.Write(samples);
        return recorder.Finish()!;
    }

    [Theory]
    [InlineData("flac", "flac")]
    [InlineData("aac", "m4a")]
    [InlineData("mp3", "mp3")]
    public async System.Threading.Tasks.Task EncodesWithTheWindowsEncoders(string format, string extension)
    {
        string wav = ToneWav();
        string output = Path.Combine(_directory, "Game." + extension);
        var outcome = await AudioEncoder.FinishAsync(wav, output, format);
        // Windows N and Server images can lack the encoders; the WAV then stands in.
        if (outcome.EncodeError is not null)
        {
            Assert.Equal(Path.Combine(_directory, "Game.wav"), outcome.Path);
            Assert.False(File.Exists(output));
            return;
        }
        Assert.Equal(output, outcome.Path);
        Assert.False(File.Exists(wav));
        byte[] f = File.ReadAllBytes(output);
        Assert.True(f.Length > 1000);
        switch (format)
        {
            case "flac": Assert.Equal("fLaC"u8.ToArray(), f[..4]); break;
            case "aac": Assert.Equal("ftyp"u8.ToArray(), f[4..8]); break;
            case "mp3": Assert.True(f[..3].AsSpan().SequenceEqual("ID3"u8) || (f[0] == 0xFF && (f[1] & 0xE0) == 0xE0)); break;
        }
    }

    [Fact]
    public async System.Threading.Tasks.Task AFailedEncodeKeepsTheWav()
    {
        string wav = ToneWav();
        Directory.CreateDirectory(_directory);
        File.WriteAllBytes(Path.Combine(_directory, "Game.wav"), Array.Empty<byte>());
        var outcome = await AudioEncoder.FinishAsync(wav, Path.Combine(_directory, "Game.flac"), "opus");
        Assert.NotNull(outcome.EncodeError);
        Assert.Equal(Path.Combine(_directory, "Game-1.wav"), outcome.Path);
        Assert.Equal(44 + WavRecorder.SampleRate * 4, new FileInfo(outcome.Path).Length);
        Assert.False(File.Exists(wav));
    }

    [Fact]
    public async System.Threading.Tasks.Task ACancelledEncodeKeepsTheWav()
    {
        string wav = ToneWav();
        string output = Path.Combine(_directory, "Game.flac");
        var outcome = await AudioEncoder.FinishAsync(wav, output, "flac",
            new System.Threading.CancellationToken(canceled: true));
        Assert.NotNull(outcome.EncodeError);
        Assert.Equal(Path.Combine(_directory, "Game.wav"), outcome.Path);
        Assert.False(File.Exists(output));
        Assert.False(File.Exists(wav));
    }

    [Fact]
    public void KeepAsWavNumbersATakenName()
    {
        string wav = ToneWav();
        Directory.CreateDirectory(_directory);
        File.WriteAllBytes(Path.Combine(_directory, "Game.wav"), Array.Empty<byte>());
        Assert.Equal(Path.Combine(_directory, "Game-1.wav"),
            AudioEncoder.KeepAsWav(wav, Path.Combine(_directory, "Game.mp3")));
    }

    [Fact]
    public void ManyWritesAllReachTheFileInOrder()
    {
        var recorder = new WavRecorder();
        recorder.Start(_directory, "Game", Stamp);
        for (int i = 0; i < 2000; i++)
            recorder.Write(new[] { i / 4000f, -i / 4000f });
        string path = recorder.Finish()!;
        Assert.Null(recorder.LastError);
        byte[] f = File.ReadAllBytes(path);
        Assert.Equal(44 + 2000 * 4, f.Length);
        Assert.Equal((uint)(2000 * 4), BinaryPrimitives.ReadUInt32LittleEndian(f.AsSpan(40)));
        for (int i = 0; i < 2000; i += 397)
            Assert.Equal((short)MathF.Round(i / 4000f * 32767),
                BinaryPrimitives.ReadInt16LittleEndian(f.AsSpan(44 + i * 4)));
    }

    [Fact]
    public void WavSessionsDoNotOverwriteEachOther()
    {
        var recorder = new WavRecorder();
        recorder.Start(_directory, "Game", Stamp);
        string first = recorder.Finish()!;
        recorder.Start(_directory, "Game", Stamp);
        string second = recorder.Finish()!;
        Assert.Equal("Game-2026-11-29-090507-1.wav", Path.GetFileName(second));
        Assert.NotEqual(first, second);
    }
}
