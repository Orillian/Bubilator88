using System;
using System.Globalization;
using System.IO;
using System.IO.Compression;

namespace Bubilator88.Windows;

/// <summary>
/// A VGM recording session: the sound chip's register writes rather than
/// audio, logged by the core (<c>b88_vgm_start</c> / <c>b88_vgm_stop</c>).
/// Port of macOS <c>Bubilator88/Audio/VGMRecorder.swift</c>.
///
/// <para>This class only owns the session's file. The log counts emulated time,
/// so it is unaffected by emulation speed and pauses, and it does not touch
/// the audio path. A reset or state load mid-session is handled by the core,
/// which rewrites the chip state into the log and carries on.</para>
/// </summary>
internal sealed class VgmRecorder
{
    /// <summary>Settings key for each format. <c>vgz</c> is the same file
    /// gzip-compressed; players read either.</summary>
    public const string FormatVgm = "vgm";
    public const string FormatVgz = "vgz";

    /// <summary>The settings value, or <c>vgz</c> for anything else (macOS
    /// also stores its audio formats under the same key, which Windows can't record).</summary>
    public static string NormalizeFormat(string? format)
        => format is FormatVgm or FormatVgz ? format : FormatVgz;

    public bool IsRecording { get; private set; }

    /// <summary>The current (or most recent) session's file.</summary>
    public string? OutputPath { get; private set; }

    /// <summary>The game title for the GD3 tag, empty when there is none. Kept
    /// from <see cref="Start"/> so a disk swapped mid-session does not rename the tag.</summary>
    public string GameName { get; private set; } = "";

    private string _format = FormatVgz;

    /// <summary>Name the session's file and mark it running. Start the core's
    /// log alongside this. <paramref name="baseName"/> names the file;
    /// <paramref name="gameName"/> is the GD3 game title.</summary>
    public void Start(string directory, string format, string baseName, string gameName, DateTime now)
    {
        if (IsRecording) return;
        Directory.CreateDirectory(directory);
        string stem = $"{Sanitize(baseName)}-{now.ToString("yyyy-MM-dd-HHmmss", CultureInfo.InvariantCulture)}";
        _format = NormalizeFormat(format);
        GameName = gameName;
        OutputPath = UnusedPath(directory, stem, _format);
        IsRecording = true;
    }

    /// <summary>End the session and write <paramref name="log"/>, the
    /// uncompressed file the core returned. Returns the file written, or null
    /// when there was no log to write.</summary>
    public string? Finish(byte[]? log)
    {
        if (!IsRecording) return null;
        IsRecording = false;
        if (log is null || log.Length == 0 || OutputPath is null) return null;
        AtomicStateFile.Write(OutputPath, stream =>
        {
            if (_format == FormatVgz)
            {
                using var gzip = new GZipStream(stream, CompressionLevel.Optimal, leaveOpen: true);
                gzip.Write(log);
            }
            else
            {
                stream.Write(log);
            }
        });
        return OutputPath;
    }

    /// <summary><c>stem.ext</c>, or <c>stem-1.ext</c>, <c>stem-2.ext</c>… when it
    /// is taken: the name only has one-second resolution, so two sessions can share it.</summary>
    public static string UnusedPath(string directory, string stem, string extension)
    {
        string path = Path.Combine(directory, $"{stem}.{extension}");
        for (int n = 1; File.Exists(path); n++)
            path = Path.Combine(directory, $"{stem}-{n}.{extension}");
        return path;
    }

    /// <summary>A file-name-safe version of <paramref name="name"/>: path and
    /// reserved characters and control characters become <c>_</c>; empty or
    /// blank becomes <c>Bubilator88</c>. Mirrors macOS <c>AudioRecorder.sanitize</c>.</summary>
    public static string Sanitize(string? name)
    {
        string trimmed = (name ?? "").Trim();
        if (trimmed.Length == 0) return "Bubilator88";
        var chars = trimmed.ToCharArray();
        for (int i = 0; i < chars.Length; i++)
            if ("/\\:*?\"<>|".IndexOf(chars[i]) >= 0 || char.IsControl(chars[i]))
                chars[i] = '_';
        return new string(chars);
    }
}
