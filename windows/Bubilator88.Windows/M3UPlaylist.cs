using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text;

namespace Bubilator88.Windows;

/// <summary>
/// Parsing for <c>.m3u</c> / <c>.m3u8</c> playlists: one disk image path per
/// line, blank lines and <c>#</c> comments ignored, relative paths taken from
/// the playlist's own folder. Ported from macOS <c>M3UPlaylist.swift</c>; it
/// only reads and interprets the file and takes no part in mounting.
/// </summary>
internal static class M3UPlaylist
{
    /// <summary>Whether a path is a playlist, judged from the extension alone.</summary>
    public static bool IsPlaylist(string path)
    {
        string ext = Path.GetExtension(path).ToLowerInvariant();
        return ext is ".m3u" or ".m3u8";
    }

    /// <summary>Entry paths of playlist text. Each entry is absolute,
    /// <c>~</c>-relative, or relative to <paramref name="baseDirectory"/>.</summary>
    public static IReadOnlyList<string> EntryPaths(string text, string baseDirectory) =>
        text.Split(['\r', '\n'])
            .Select(line => line.Trim())
            .Where(line => line.Length > 0 && !line.StartsWith('#'))
            .Select(line => ResolveEntry(line, baseDirectory))
            .ToList();

    /// <summary>Reads a playlist and returns its entry paths, or null if it
    /// cannot be read.</summary>
    /// <remarks><c>.m3u8</c> is UTF-8 by definition, but <c>.m3u</c> historically
    /// uses the system encoding, and Shift-JIS <c>.m3u</c> files with Japanese
    /// file names are common for PC-88 disks. A file that does not decode as
    /// UTF-8 therefore falls back to Shift-JIS, as on macOS.</remarks>
    public static IReadOnlyList<string>? EntryPaths(string playlistPath)
    {
        byte[] bytes;
        try { bytes = File.ReadAllBytes(playlistPath); }
        catch (Exception) { return null; }

        string text;
        try
        {
            text = new UTF8Encoding(encoderShouldEmitUTF8Identifier: false, throwOnInvalidBytes: true).GetString(bytes);
        }
        catch (DecoderFallbackException)
        {
            Encoding.RegisterProvider(CodePagesEncodingProvider.Instance);
            text = Encoding.GetEncoding(932).GetString(bytes);
        }
        text = text.TrimStart('﻿');

        string baseDirectory = Path.GetDirectoryName(Path.GetFullPath(playlistPath)) ?? "";
        return EntryPaths(text, baseDirectory);
    }

    private static string ResolveEntry(string entry, string baseDirectory) =>
        Path.GetFullPath(LaunchRequest.ExpandTilde(entry), baseDirectory);
}
