using System;
using System.Globalization;
using System.IO;

namespace Bubilator88.Windows;

/// <summary>
/// Formats and file naming shared by the audio (<see cref="WavRecorder"/>) and
/// sound chip (<see cref="VgmRecorder"/>) recorders.
/// </summary>
internal static class RecordingFiles
{
    /// <summary>Settings keys for each format, shared with macOS
    /// <c>Settings.recordingFormat</c>. <c>vgz</c> is VGM gzip-compressed.</summary>
    public const string FormatWav = "wav";
    public const string FormatFlac = "flac";
    public const string FormatAac = "aac";
    public const string FormatMp3 = "mp3";
    public const string FormatVgm = "vgm";
    public const string FormatVgz = "vgz";

    /// <summary>The settings value, or <c>wav</c> (the macOS default) for
    /// anything else, including the macOS-only <c>alac</c>.</summary>
    public static string NormalizeFormat(string? format)
        => format is FormatWav or FormatFlac or FormatAac or FormatMp3 or FormatVgm or FormatVgz
            ? format : FormatWav;

    /// <summary>Whether <paramref name="format"/> logs the sound chip rather than audio.</summary>
    public static bool IsSoundChip(string format) => format is FormatVgm or FormatVgz;

    /// <summary>Whether <paramref name="format"/> is audio encoded from a WAV
    /// when the session ends (<see cref="AudioEncoder"/>).</summary>
    public static bool IsEncoded(string format) => format is FormatFlac or FormatAac or FormatMp3;

    /// <summary>The file extension a <paramref name="format"/> recording gets.
    /// AAC goes in an MPEG-4 audio container, as on macOS.</summary>
    public static string Extension(string format) => format == FormatAac ? "m4a" : format;

    /// <summary>A free path for a new recording in <paramref name="directory"/>:
    /// <c>name-yyyy-MM-dd-HHmmss.ext</c>, numbered when taken. Creates the directory.</summary>
    public static string NewPath(string directory, string baseName, DateTime now, string extension,
        string? alsoFreeAs = null)
    {
        Directory.CreateDirectory(directory);
        string stem = $"{Sanitize(baseName)}-{now.ToString("yyyy-MM-dd-HHmmss", CultureInfo.InvariantCulture)}";
        return UnusedPath(directory, stem, extension, alsoFreeAs);
    }

    /// <summary><c>stem.ext</c>, or <c>stem-1.ext</c>, <c>stem-2.ext</c>… when it
    /// is taken: the name only has one-second resolution, so two sessions can
    /// share it. With <paramref name="alsoFreeAs"/>, the name must be free with
    /// that extension too — the file a WAV is encoded to.</summary>
    public static string UnusedPath(string directory, string stem, string extension, string? alsoFreeAs = null)
    {
        bool Taken(string path) => File.Exists(path)
            || (alsoFreeAs is not null && File.Exists(Path.ChangeExtension(path, alsoFreeAs)));
        string path = Path.Combine(directory, $"{stem}.{extension}");
        for (int n = 1; Taken(path); n++)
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
