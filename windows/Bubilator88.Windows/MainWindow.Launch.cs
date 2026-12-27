using System;
using System.Collections.Generic;
using System.IO;
using System.Threading.Tasks;

namespace Bubilator88.Windows;

// Launch arguments: the QUASI88-compatible command line the macOS app accepts
// (EmulatorViewModel+Launch.swift, docs/develop/URL_SCHEME.md). Parsing lives in
// LaunchRequest; this half validates the disks and applies the request.
public sealed partial class MainWindow
{
    /// <summary>Applies the startup command line, once the machine is running.
    /// A parse error leaves the machine as the normal launch started it.</summary>
    private void LaunchFromCommandLine()
    {
        LaunchRequest? request;
        try
        {
            request = LaunchRequest.FromCommandLine(Environment.GetCommandLineArgs(), Environment.CurrentDirectory);
        }
        // Any failure stops here: it reaching OnLoaded would tear the machine down.
        catch (Exception error)
        {
            ShowLaunchError($"Launch argument error: {error.Message}");
            return;
        }
        if (request is not null) PerformLaunch(request);
    }

    /// <summary>
    /// Validates every disk before changing anything, then swaps the disks,
    /// boot mode, clock and hardware settings and resets. As on macOS (xm8
    /// semantics), one failed validation leaves the machine untouched. The
    /// options are saved as settings; drives the request does not name are
    /// ejected.
    /// </summary>
    private void PerformLaunch(LaunchRequest req)
    {
        if (_host is not { } host) return;

        // Validation phase: the machine is not touched. Unexpected failures
        // (a malformed playlist entry path, say) are reported the same way.
        List<ResolvedLaunchMount> resolved;
        string? error;
        bool valid;
        try { valid = TryResolveLaunchMounts(req, out resolved, out error); }
        catch (Exception validationError)
        {
            ShowLaunchError($"Cannot load disk: {validationError.Message}");
            return;
        }
        if (!valid)
        {
            ShowLaunchError($"Cannot load disk: {error}");
            return;
        }

        // Apply phase. The disks go in first: mounting re-reads each file and
        // flushes the outgoing disk, so it can still fail after validation
        // (a file locked or rewritten in between). Settings change only once
        // every drive is in place, so a failure leaves them as they were and
        // the machine keeps running without a reset. A drive mounted before
        // the failure keeps its new disk, as a manual mount would; the error
        // says so.
        ReleaseMouse();
        try
        {
            PausedOperation.Run(() =>
            {
                for (int drive = 0; drive < LaunchRequest.DriveCount; drive++)
                {
                    ResolvedLaunchMount? mount = resolved.Find(m => m.Drive == drive);
                    try
                    {
                        if (mount is not null)
                            MountDiskExplicit(drive, mount.Bytes, Path.GetFileName(mount.Path), mount.Images,
                                mount.ImageIndex, mount.Path);
                        else
                            EjectDrive(drive);
                    }
                    catch (Exception mountError)
                    {
                        // Earlier drives already hold their new disks; say so
                        // rather than implying nothing changed.
                        string changed = drive == 0 ? ""
                            : " Drive 1 was already changed; its new disk stays in.";
                        throw new InvalidOperationException(
                            $"drive {drive + 1}: {mountError.Message}{changed} Settings were not changed and the machine was not reset.",
                            mountError);
                    }
                }

                if (req.System is { } mode) _bootModeIndex = (int)mode;
                if (req.Clock8MHz is { } clock) _clock8MHz = clock;
                if (req.MonitorType is { } monitor) _monitorType = monitor;
                if (req.MemoryWaitDip is { } memoryWait) _memoryWaitDip = memoryWait;
                if (req.ExtRamCards is { } cards) _extRamCards = NormalizeExtRamCards(cards);
                if (req.PcgEnabled is { } pcg) _pcgEnabled = pcg;
                SaveSettings();

                var (dipSw1, dipSw2Base) = BootSelection();
                // A cold reset: a launch switches the machine on with the new disks.
                host.Configure(_clock8MHz, dipSw1, dipSw2Base, preserveRam: false, _extRamCards, _monitorType,
                    _memoryWaitDip, _pcgEnabled, req.BootStrap);
                UpdateTextScanlineExempt();
                _sliceIndex = 0;
                SyncBootConfigUi();
                _translation.Reset();
                PublishCurrentFrame();
            });
        }
        catch (Exception applyError)
        {
            ShowLaunchError($"Launch failed: {applyError.Message}");
            return;
        }

        ShowToast(_drives[0].Occupied ? $"Launched: {_drives[0].FileName}" : "Launched");
    }

    /// <summary>
    /// Shows a launch error once no other dialog is open. ShowDialogAsync drops
    /// a request while one is up, and a launch runs at the end of startup, when
    /// another dialog may already be showing; a failed launch must never be silent.
    /// </summary>
    private async void ShowLaunchError(string message)
    {
        while (_dialogOpen) await Task.Delay(200);
        ShowError(message);
    }

    /// <summary>Reflects the boot mode and clock in the menus and status bar.</summary>
    private void SyncBootConfigUi()
    {
        (_bootModeIndex switch { 1 => BootN88V1H, 2 => BootN88V1S, 3 => BootNBasic, _ => BootN88V2 }).IsChecked = true;
        (_clock8MHz ? Clock8 : Clock4).IsChecked = true;
        ModeLabel.Text = _bootModeIndex switch { 1 => "N88-V1H", 2 => "N88-V1S", 3 => "N-BASIC", _ => "N88-V2" };
        ClockLabel.Text = _clock8MHz ? "8MHz" : "4MHz";
    }

    /// <summary>A validated mount for one drive. For a playlist, <c>Path</c> is
    /// the entry's own file, so disk write-back goes there.</summary>
    private sealed record ResolvedLaunchMount(int Drive, string Path, byte[] Bytes,
        EmulatorHost.ImageInfo[] Images, int ImageIndex);

    /// <summary>
    /// Resolves the request down to which image of which file goes in which
    /// drive. Reads and probes the files but never touches the machine. An
    /// omitted image index depends on how many images a file has, so the
    /// counts are found first and handed to <see cref="LaunchRequest.ResolveMounts"/>.
    /// </summary>
    private bool TryResolveLaunchMounts(LaunchRequest req, out List<ResolvedLaunchMount> resolved, out string? error)
    {
        resolved = new List<ResolvedLaunchMount>();
        error = null;
        if (req.Disks.Count == 0) return true;
        if (req.IsPlaylistLaunch) return TryResolvePlaylistMounts(req, resolved, out error);

        var parsed = new Dictionary<string, (byte[] Bytes, EmulatorHost.ImageInfo[] Images)>(StringComparer.OrdinalIgnoreCase);
        foreach (LaunchDiskSpec spec in req.Disks)
        {
            if (parsed.ContainsKey(spec.Path)) continue;
            if (!TryReadDisk(spec.Path, out var disk, out error)) return false;
            parsed[spec.Path] = disk;
        }

        foreach (LaunchMount mount in LaunchRequest.ResolveMounts(req.Disks, i => parsed[req.Disks[i].Path].Images.Length))
        {
            var (bytes, images) = parsed[mount.Path];
            // No rounding into range, unlike QUASI88: a launcher's mistake is reported.
            if (mount.ImageIndex >= images.Length)
            {
                error = $"\"{mount.Path}\" has no image {mount.ImageIndex + 1} (it contains {images.Length} image(s)).";
                return false;
            }
            resolved.Add(new ResolvedLaunchMount(mount.Drive, mount.Path, bytes, images, mount.ImageIndex));
        }
        return true;
    }

    /// <summary>
    /// Resolves a playlist, treating an entry as a d88 image: the image number
    /// is the entry number. Each entry mounts as an independent source file,
    /// from its first image, as the GUI's playlist mount does on macOS.
    /// </summary>
    private bool TryResolvePlaylistMounts(LaunchRequest req, List<ResolvedLaunchMount> resolved, out string? error)
    {
        string playlistPath = req.Disks[0].Path;
        if (M3UPlaylist.EntryPaths(playlistPath) is not { } entries)
        {
            error = $"Cannot read \"{playlistPath}\". The file does not exist or is not accessible.";
            return false;
        }
        if (entries.Count == 0)
        {
            error = $"\"{playlistPath}\" contains no disk image entries.";
            return false;
        }

        foreach (LaunchMount mount in LaunchRequest.ResolveMounts(req.Disks, _ => entries.Count))
        {
            if (mount.ImageIndex >= entries.Count)
            {
                error = $"\"{playlistPath}\" has no entry {mount.ImageIndex + 1} (it contains {entries.Count} entries).";
                return false;
            }
            string entry = entries[mount.ImageIndex];
            if (!TryReadDisk(entry, out var disk, out error)) return false;
            resolved.Add(new ResolvedLaunchMount(mount.Drive, entry, disk.Bytes, disk.Images, 0));
        }
        error = null;
        return true;
    }

    /// <summary>Checks that one disk can be read and parsed as D88.</summary>
    private bool TryReadDisk(string path, out (byte[] Bytes, EmulatorHost.ImageInfo[] Images) disk, out string? error)
    {
        disk = default;
        byte[] bytes;
        try { bytes = File.ReadAllBytes(path); }
        catch (Exception)
        {
            error = $"Cannot read \"{path}\". The file does not exist or is not accessible.";
            return false;
        }
        if (_host!.ProbeDisk(bytes, out var images) <= 0)
        {
            error = $"\"{path}\" is not a valid D88 disk image.";
            return false;
        }
        disk = (bytes, images);
        error = null;
        return true;
    }
}
