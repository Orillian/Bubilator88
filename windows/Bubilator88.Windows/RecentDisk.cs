using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Runtime.InteropServices;

namespace Bubilator88.Windows;

/// <summary>One Recent Files entry: a disk image or playlist, or two disk
/// images opened together, one for each drive (macOS <c>RecentDiskEntry</c>).</summary>
internal sealed record RecentDisk(string Path, string? Companion = null)
{
    /// <summary>The files to open: one, or two for a pair.</summary>
    public IReadOnlyList<string> Paths => Companion is null ? [Path] : [Path, Companion];

    /// <summary>The entry as the Recent Files menu shows it.</summary>
    public string MenuTitle =>
        $"{string.Join(" + ", Paths.Select(System.IO.Path.GetFileName))}  —  {System.IO.Path.GetDirectoryName(Path)}";

    /// <summary>The entry as recent.json holds it: the path, or both paths of a
    /// pair with a line break between, which no path can contain. The file stays
    /// a list of strings, so a version from before pairs still reads it and only
    /// drops the pairs.</summary>
    public string Serialized => string.Join('\n', Paths);

    public static RecentDisk Parse(string serialized)
    {
        string[] paths = serialized.Split('\n', 2);
        return new RecentDisk(paths[0], paths.Length > 1 ? paths[1] : null);
    }

    /// <summary>Puts an entry at the top of the list. A pair and either of its
    /// disks opened alone are separate entries.</summary>
    public static void AddToTop(List<RecentDisk> list, RecentDisk entry, int limit)
    {
        list.RemoveAll(e => string.Equals(e.Serialized, entry.Serialized, StringComparison.OrdinalIgnoreCase));
        list.Insert(0, entry);
        if (list.Count > limit) list.RemoveRange(limit, list.Count - limit);
    }

    /// <summary>Files chosen together in the order they go into the drives: by
    /// name, as Explorer sorts them, because the picker and a drop give no useful
    /// order. Files of the same name go by their folders.</summary>
    public static IReadOnlyList<string> InDriveOrder(IEnumerable<string> paths) =>
        paths.OrderBy(p => System.IO.Path.GetFileNameWithoutExtension(p), ExplorerOrder)
            .ThenBy(p => p, ExplorerOrder)
            .ToList();

    private static readonly Comparer<string> ExplorerOrder = Comparer<string>.Create(StrCmpLogicalW);

    [DllImport("shlwapi.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
    private static extern int StrCmpLogicalW(string first, string second);
}
