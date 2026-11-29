using System;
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
    public bool IsRecording { get; private set; }

    /// <summary>The current (or most recent) session's file.</summary>
    public string? OutputPath { get; private set; }

    /// <summary>The game title for the GD3 tag, empty when there is none. Kept
    /// from <see cref="Start"/> so a disk swapped mid-session does not rename the tag.</summary>
    public string GameName { get; private set; } = "";

    private bool _compressed = true;

    /// <summary>Name the session's file and mark it running. Start the core's
    /// log alongside this. <paramref name="format"/> is <c>vgm</c> or <c>vgz</c>;
    /// <paramref name="baseName"/> names the file; <paramref name="gameName"/>
    /// is the GD3 game title.</summary>
    public void Start(string directory, string format, string baseName, string gameName, DateTime now)
    {
        if (IsRecording) return;
        _compressed = format != RecordingFiles.FormatVgm;
        string extension = _compressed ? RecordingFiles.FormatVgz : RecordingFiles.FormatVgm;
        OutputPath = RecordingFiles.NewPath(directory, baseName, now, extension);
        GameName = gameName;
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
            if (_compressed)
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
}
