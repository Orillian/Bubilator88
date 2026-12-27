using System;
using System.IO;
using System.Linq;
using Microsoft.UI.Xaml;
using Windows.ApplicationModel.DataTransfer;
using Windows.Storage;

namespace Bubilator88.Windows;

// Drag and drop: a disk image dropped on the window is mounted as the Disk
// menu's "Drive 1&2" does (image 0 → drive 1, image 1 → drive 2), and
// two images dropped together go one into each drive. The machine then boots
// from a power cycle unless the settings say otherwise.
public sealed partial class MainWindow
{
    /// <summary>Extensions the shell can mount today (the Disk menu's pickers
    /// accept the same two).</summary>
    private static readonly string[] DroppableDiskExtensions = { ".d88", ".d77" };

    private static bool IsDroppableDisk(string path) =>
        M3UPlaylist.IsPlaylist(path) ||
        DroppableDiskExtensions.Contains(Path.GetExtension(path), StringComparer.OrdinalIgnoreCase);

    private bool _dropBusy;

    private void OnRootDragOver(object sender, DragEventArgs e)
    {
        // The file names are only readable asynchronously, so accept any file
        // drop here and let OnRootDrop reject what it cannot mount.
        e.AcceptedOperation = e.DataView.Contains(StandardDataFormats.StorageItems)
            ? DataPackageOperation.Copy
            : DataPackageOperation.None;
        if (e.AcceptedOperation != DataPackageOperation.None && e.DragUIOverride is { } ui)
        {
            ui.Caption = "Mount disk";
            ui.IsGlyphVisible = false;
        }
    }

    private async void OnRootDrop(object sender, DragEventArgs e)
    {
        if (_host is null || !e.DataView.Contains(StandardDataFormats.StorageItems)) return;
        // A second drop during the first one's mount and reset would overlap it.
        if (_dropBusy) return;
        _dropBusy = true;

        var deferral = e.GetDeferral();
        try
        {
            var items = await e.DataView.GetStorageItemsAsync();
            var files = items.OfType<StorageFile>().ToList();
            // Only disk images pair up; a playlist fills both drives itself.
            if (files.Count != items.Count || files.Count is not (1 or 2) ||
                (files.Count == 2 && files.Any(f => M3UPlaylist.IsPlaylist(f.Path))))
            {
                ShowError("Drop one disk image or playlist, or two disk images, at a time.");
                return;
            }
            if (files.Find(f => !IsDroppableDisk(f.Path)) is { } unsupported)
            {
                ShowError($"Unsupported file type: {unsupported.Name}");
                return;
            }
            bool mounted = MountDisks(files.Select(f => f.Path).ToList());
            // A dropped disk boots from a cold start, as on macOS; Auto Boot
            // (a hot reset) covers the menu mounts only.
            if (mounted && _coldBootOnDrop) ResetAndRun(cold: true);
        }
        catch (Exception ex)
        {
            ShowError($"Drop failed: {ex.Message}");
        }
        finally
        {
            _dropBusy = false;
            deferral.Complete();
        }
    }
}
