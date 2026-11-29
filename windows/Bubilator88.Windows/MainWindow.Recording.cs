using System;
using System.Diagnostics;
using Microsoft.UI.Xaml;
using Windows.Storage;
using Windows.Storage.Pickers;
using WinRT.Interop;

namespace Bubilator88.Windows;

/// <summary>
/// VGM recording from the Control menu — a port of the macOS VGM path in
/// <c>EmulatorViewModel+Audio.swift</c>. Windows has no audio or video
/// recording, so the sound chip log is the only recording format.
///
/// <para>The core counts emulated time, so recording needs no x1 speed lock and
/// keeps going across pauses, fast-forward, resets and state loads.</para>
/// </summary>
public sealed partial class MainWindow
{
    private readonly VgmRecorder _vgmRecorder = new();
    private bool _startingRecording;

    private string _recordingFormat = VgmRecorder.FormatVgz; // vgm/vgz
    private bool _recordingAutoSave = true;                   // matches macOS Settings.recordingAutoSave default
    private string? _recordingDirectory;                      // null = default (~/Music)

    private string DefaultRecordingDirectory => _recordingDirectory
        ?? Environment.GetFolderPath(Environment.SpecialFolder.MyMusic);

    private void OnToggleRecording(object sender, RoutedEventArgs e)
    {
        if (_vgmRecorder.IsRecording) StopVgmRecording(interactive: true);
        else StartVgmRecording();
        // The status-bar indicator takes focus when clicked and then hides;
        // hand the keyboard back to the emulation view.
        if (ReferenceEquals(sender, RecordingIndicator)) RestoreEmulatorFocus();
    }

    private async void StartVgmRecording()
    {
        if (_host is null || _vgmRecorder.IsRecording || _startingRecording) return;
        _startingRecording = true;
        try
        {
            string? directory = DefaultRecordingDirectory;
            if (!_recordingAutoSave)
            {
                var picker = new FolderPicker { SuggestedStartLocation = PickerLocationId.MusicLibrary };
                picker.FileTypeFilter.Add("*");
                InitializeWithWindow.Initialize(picker, WindowNative.GetWindowHandle(this));
                StorageFolder? folder = await picker.PickSingleFolderAsync();
                directory = folder?.Path;
            }
            // The window may have closed, or the host gone, while the picker was up.
            if (directory is null || _host is null || _automationClosing) return;

            // The mounted disk's name names the file and the GD3 title. With no
            // disk the file still needs a name, but the title stays empty rather
            // than naming the emulator.
            string diskName = _drives[0].Occupied ? _drives[0].FileName : "";
            try
            {
                _vgmRecorder.Start(directory, _recordingFormat, diskName, diskName, DateTime.Now);
            }
            catch (Exception ex)
            {
                ShowToast($"Recording failed: {ex.Message}");
                return;
            }
            _host.StartVgm();
            UpdateRecordingUi();
            ShowToast($"Recording to {System.IO.Path.GetFileName(_vgmRecorder.OutputPath)}");
        }
        finally { _startingRecording = false; }
    }

    /// <summary>Stop the VGM log and write its file. Synchronous so it also
    /// finishes while the window closes; <paramref name="interactive"/> is false
    /// then, so nothing is shown.</summary>
    private void StopVgmRecording(bool interactive)
    {
        if (!_vgmRecorder.IsRecording || _host is null) return;
        string? written;
        try
        {
            written = _vgmRecorder.Finish(_host.StopVgm(_vgmRecorder.GameName));
        }
        catch (Exception ex)
        {
            if (interactive) { UpdateRecordingUi(); ShowToast($"Recording failed: {ex.Message}"); }
            return;
        }
        if (!interactive) return;
        UpdateRecordingUi();
        // No log means the core's session was gone and no file was written;
        // saying "stopped" would imply the file named at start exists.
        if (written is null) { ShowToast("Recording failed"); return; }
        RevealInExplorer(written);
        ShowToast("Recording stopped");
    }

    private static void RevealInExplorer(string path)
    {
        try
        {
            Process.Start(new ProcessStartInfo("explorer.exe", $"/select,\"{path}\"") { UseShellExecute = true });
        }
        catch { /* revealing the file is a convenience */ }
    }

    /// <summary>Sync the Control menu item and the status-bar indicator with the
    /// recording state. The menu says "…" when a folder picker will follow.</summary>
    private void UpdateRecordingUi()
    {
        bool recording = _vgmRecorder.IsRecording;
        RecordItem.Text = recording ? "Stop VGM Recording"
            : _recordingAutoSave ? "Start VGM Recording" : "Start VGM Recording…";
        RecordingIndicator.Visibility = recording ? Visibility.Visible : Visibility.Collapsed;
    }
}
