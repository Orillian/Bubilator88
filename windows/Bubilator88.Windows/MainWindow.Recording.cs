using System;
using System.Diagnostics;
using Microsoft.UI.Xaml;
using Windows.Storage;
using Windows.Storage.Pickers;
using WinRT.Interop;

namespace Bubilator88.Windows;

/// <summary>
/// Audio (WAV / FLAC / AAC / MP3) and sound chip (VGM / VGZ) recording from the Control menu — a
/// port of the macOS recording path in <c>EmulatorViewModel+Audio.swift</c>.
/// The format chosen in Settings decides which one a session records.
///
/// <para>Both follow emulated time, so neither needs the x1 speed lock macOS
/// applies to audio: they keep going across pauses, fast-forward, resets and
/// state loads. Audio can be up to 0.5% off speed (see <see cref="WavRecorder"/>).</para>
/// </summary>
public sealed partial class MainWindow
{
    private readonly VgmRecorder _vgmRecorder = new();
    private readonly WavRecorder _wavRecorder = new();
    private bool _startingRecording;

    /// <summary>For a FLAC / AAC / MP3 session: the format and the file the
    /// intermediate WAV is encoded to when it stops. Null for a WAV session.</summary>
    private (string Format, string OutputPath)? _pendingEncode;

    /// <summary>Output paths of encoded sessions whose file is not written yet,
    /// so a session started meanwhile — in the same second — names another.</summary>
    private readonly System.Collections.Generic.HashSet<string> _reservedOutputs = new(StringComparer.OrdinalIgnoreCase);

    /// <summary>Encodes still running; the window waits for them when it closes.</summary>
    private readonly System.Collections.Generic.List<System.Threading.Tasks.Task> _encodes = new();

    /// <summary>Set once <c>OnClosed</c> runs, so an encode that finishes
    /// afterwards neither toasts nor opens Explorer.</summary>
    private bool _windowClosed;

    private string _recordingFormat = RecordingFiles.FormatWav; // wav/vgm/vgz
    private bool _recordingAutoSave = true;                     // matches macOS Settings.recordingAutoSave default
    private string? _recordingDirectory;                        // null = default (~/Music)

    private bool IsRecording => _vgmRecorder.IsRecording || _wavRecorder.IsRecording;

    private string DefaultRecordingDirectory => _recordingDirectory
        ?? Environment.GetFolderPath(Environment.SpecialFolder.MyMusic);

    private void OnToggleRecording(object sender, RoutedEventArgs e)
    {
        if (IsRecording) StopRecording(interactive: true);
        else StartRecording();
        // The status-bar indicator takes focus when clicked and then hides;
        // hand the keyboard back to the emulation view.
        if (ReferenceEquals(sender, RecordingIndicator)) RestoreEmulatorFocus();
    }

    private async void StartRecording()
    {
        if (_host is null || IsRecording || _startingRecording) return;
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
            string format = _recordingFormat;
            string? path;
            try
            {
                if (RecordingFiles.IsSoundChip(format))
                {
                    _vgmRecorder.Start(directory, format, diskName, diskName, DateTime.Now);
                    _host.StartVgm();
                    path = _vgmRecorder.OutputPath;
                }
                else if (RecordingFiles.IsEncoded(format))
                {
                    // Record a WAV in the temp folder; it is encoded into the
                    // named file when the session stops.
                    path = RecordingFiles.NewPath(directory, diskName, DateTime.Now, RecordingFiles.Extension(format),
                        _reservedOutputs);
                    string wav = System.IO.Path.Combine(System.IO.Path.GetTempPath(), "Bubilator88",
                        $"recording-{Guid.NewGuid():N}.wav");
                    _wavRecorder.StartFile(wav);
                    _pendingEncode = (format, path);
                    _reservedOutputs.Add(path);
                    _host.AudioRecorder = _wavRecorder;
                }
                else
                {
                    _wavRecorder.Start(directory, diskName, DateTime.Now);
                    _pendingEncode = null;
                    _host.AudioRecorder = _wavRecorder;
                    path = _wavRecorder.OutputPath;
                }
            }
            catch (Exception ex)
            {
                // Undo a half-made start (StartVgm can fail after the recorder
                // has started), so the UI does not show a session that isn't running.
                _host.AudioRecorder = null;
                if (_pendingEncode is { } pending) _reservedOutputs.Remove(pending.OutputPath);
                _pendingEncode = null;
                _vgmRecorder.Finish(null);
                if (_wavRecorder.Finish() is { } partial) TryDeleteFile(partial);
                UpdateRecordingUi();
                ShowToast($"Recording failed: {ex.Message}");
                return;
            }
            UpdateRecordingUi();
            ShowToast($"Recording to {System.IO.Path.GetFileName(path)}");
        }
        finally { _startingRecording = false; }
    }

    /// <summary>Stop the session and finish its file. When the window closes
    /// <paramref name="interactive"/> is false: nothing is shown, and a FLAC /
    /// AAC / MP3 session is kept as a WAV rather than encoded, so closing never
    /// waits on an encode.</summary>
    private void StopRecording(bool interactive)
    {
        if (!IsRecording || _host is null) return;
        string? written;
        string? writeError = null;
        var encode = _pendingEncode;
        _pendingEncode = null;
        try
        {
            if (_vgmRecorder.IsRecording)
            {
                encode = null;
                written = _vgmRecorder.Finish(_host.StopVgm(_vgmRecorder.GameName));
            }
            else
            {
                // Detach under the host's lock so no drain is mid-write when the file closes.
                lock (_host.SyncRoot) _host.AudioRecorder = null;
                written = _wavRecorder.Finish();
                // A write error (a full disk) leaves a shorter but valid WAV:
                // keep it, and say it stops early.
                writeError = _wavRecorder.LastError?.Message;
            }
        }
        catch (Exception ex)
        {
            if (encode is { } failed) _reservedOutputs.Remove(failed.OutputPath);
            if (interactive) { UpdateRecordingUi(); ShowToast($"Recording failed: {ex.Message}"); }
            return;
        }
        if (written is null && encode is { } unwritten) _reservedOutputs.Remove(unwritten.OutputPath);
        if (written is not null && encode is { } e)
        {
            if (!interactive)
            {
                try { AudioEncoder.KeepAsWav(written, e.OutputPath); }
                catch { /* the WAV stays in the temp folder */ }
                _reservedOutputs.Remove(e.OutputPath);
                return;
            }
            // On the thread pool, so no part of the encode runs on the UI thread.
            string wav = written;
            var task = System.Threading.Tasks.Task.Run(
                () => AudioEncoder.FinishAsync(wav, e.OutputPath, e.Format, _encodeCancellation.Token));
            UpdateRecordingUi();
            ShowToast($"Saving {System.IO.Path.GetFileName(e.OutputPath)}…");
            TrackEncode(task, e.OutputPath, writeError);
            return;
        }
        if (!interactive) return;
        UpdateRecordingUi();
        // No log means the core's session was gone and no file was written;
        // saying "stopped" would imply the file named at start exists.
        if (written is null) { ShowToast("Recording failed"); return; }
        RevealInExplorer(written);
        ShowToast(writeError is null ? "Recording stopped" : $"Recording stopped early: {writeError}");
    }

    private async void TrackEncode(System.Threading.Tasks.Task<AudioEncoder.Outcome> task,
        string outputPath, string? writeError)
    {
        _encodes.Add(task);
        try
        {
            AudioEncoder.Outcome outcome;
            try { outcome = await task; }
            catch (Exception ex)
            {
                // FinishAsync reports its failures in the outcome; this is unexpected.
                if (!_windowClosed) ShowToast($"Recording failed: {ex.Message}");
                return;
            }
            // The window closed while this ran (OnClosed cancelled it and kept
            // the WAV): there is nothing left to show the result on.
            if (_windowClosed) return;
            // Revealed even when it is the intermediate WAV in the temp folder,
            // so the user can still find a recording the save folder refused.
            RevealInExplorer(outcome.Path);
            ShowToast(outcome.InTempFolder
                    ? $"Couldn't save to the recording folder ({outcome.EncodeError}); the WAV is at {outcome.Path}"
                : outcome.EncodeError is not null ? $"Encoding failed, saved as WAV: {outcome.EncodeError}"
                : writeError is not null ? $"Recording saved, but it stops early: {writeError}"
                : "Recording saved");
        }
        finally
        {
            _encodes.Remove(task);
            _reservedOutputs.Remove(outputPath);
        }
    }

    /// <summary>Cancels encodes when the window closes.</summary>
    private readonly System.Threading.CancellationTokenSource _encodeCancellation = new();

    /// <summary>Cancel encodes still running when the window closes, and wait
    /// while each keeps its recording as a WAV — quick, unlike finishing the
    /// encode, so the process does not exit with the WAV in the temp folder.</summary>
    private void WaitForEncodes()
    {
        _encodeCancellation.Cancel();
        foreach (var task in _encodes.ToArray())
        {
            try { task.GetAwaiter().GetResult(); } catch { /* reported nowhere: the window is gone */ }
        }
    }

    private static void TryDeleteFile(string path)
    {
        try { System.IO.File.Delete(path); } catch { /* a leftover file is harmless */ }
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
    /// recording state and format. The menu says "…" when a folder picker will
    /// follow. Labels match the macOS Control menu.</summary>
    private void UpdateRecordingUi()
    {
        string kind = _vgmRecorder.IsRecording || (!IsRecording && RecordingFiles.IsSoundChip(_recordingFormat))
            ? "VGM" : "Audio";
        RecordItem.Text = IsRecording ? $"Stop {kind} Recording"
            : _recordingAutoSave ? $"Start {kind} Recording" : $"Start {kind} Recording…";
        RecordingIndicator.Visibility = IsRecording ? Visibility.Visible : Visibility.Collapsed;
        string tip = _vgmRecorder.IsRecording ? "Stop VGM recording" : "Stop audio recording";
        Microsoft.UI.Xaml.Controls.ToolTipService.SetToolTip(RecordingIndicator, tip);
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(RecordingIndicator, tip);
    }
}
