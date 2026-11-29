using System;
using System.Collections.Generic;
using System.Threading;
using System.Threading.Tasks;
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
///
/// <para>FLAC / AAC / MP3 sessions record a WAV in the save folder and encode
/// it when they stop (<see cref="AudioEncoder"/>). Whenever that does not
/// happen — the encode fails, the WAV stops early, the window closes — the
/// WAV is what the user keeps.</para>
/// </summary>
public sealed partial class MainWindow
{
    private readonly VgmRecorder _vgmRecorder = new();
    private readonly WavRecorder _wavRecorder = new();
    private bool _startingRecording;

    /// <summary>The format a running WAV session is encoded to when it stops,
    /// or null for a plain WAV session.</summary>
    private string? _encodeFormat;

    /// <summary>Encodes still running, and what cancels them when the window closes.</summary>
    private readonly List<Task> _encodes = new();
    private readonly CancellationTokenSource _encodeCancellation = new();

    /// <summary>Set once <c>OnClosed</c> runs, so an encode that finishes
    /// afterwards neither toasts nor opens Explorer.</summary>
    private bool _windowClosed;

    private string _recordingFormat = RecordingFiles.FormatWav; // wav/flac/aac/mp3/vgm/vgz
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
            // (A library or other virtual location has no path.)
            if (string.IsNullOrEmpty(directory) || _host is null || _automationClosing) return;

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
                else
                {
                    _encodeFormat = RecordingFiles.IsEncoded(format) ? format : null;
                    _wavRecorder.Start(directory, diskName, DateTime.Now,
                        _encodeFormat is null ? null : RecordingFiles.Extension(_encodeFormat));
                    _host.AudioRecorder = _wavRecorder;
                    path = _encodeFormat is null ? _wavRecorder.OutputPath
                        : System.IO.Path.ChangeExtension(_wavRecorder.OutputPath, RecordingFiles.Extension(format));
                }
            }
            catch (Exception ex)
            {
                // Undo a half-made start (StartVgm can fail after the recorder
                // has started), so the UI does not show a session that isn't running.
                _host.AudioRecorder = null;
                _encodeFormat = null;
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
    /// <paramref name="interactive"/> is false: nothing is shown, and an
    /// encoded session keeps its WAV rather than being encoded.</summary>
    private void StopRecording(bool interactive)
    {
        if (!IsRecording || _host is null) return;
        string? written;
        string? writeError = null;
        string? encodeFormat = _encodeFormat;
        _encodeFormat = null;
        try
        {
            if (_vgmRecorder.IsRecording)
            {
                encodeFormat = null;
                written = _vgmRecorder.Finish(_host.StopVgm(_vgmRecorder.GameName));
            }
            else
            {
                // Detach under the host's lock so no drain is mid-write when the file closes.
                lock (_host.SyncRoot) _host.AudioRecorder = null;
                written = _wavRecorder.Finish();
                writeError = _wavRecorder.LastError?.Message;
            }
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
        // A WAV that stopped early (or may be incomplete) is kept as it is.
        if (encodeFormat is not null && writeError is null)
        {
            string wav = written;
            var task = Task.Run(() => AudioEncoder.FinishAsync(wav, encodeFormat, _encodeCancellation.Token));
            ShowToast("Saving recording…");
            TrackEncode(task);
            return;
        }
        // Named in the toast rather than revealed in Explorer, which would take
        // the focus (and cover a fullscreen game) on every stop.
        string name = System.IO.Path.GetFileName(written);
        ShowToast(writeError is null ? $"Saved {name}" : $"Recording stopped early: {writeError} ({name})");
    }

    private async void TrackEncode(Task<AudioEncoder.Outcome> task)
    {
        _encodes.Add(task);
        AudioEncoder.Outcome outcome = await task; // FinishAsync reports failures in the outcome
        _encodes.Remove(task);
        if (_windowClosed) return;
        string name = System.IO.Path.GetFileName(outcome.Path);
        ShowToast(outcome.EncodeError is null ? $"Saved {name}"
            : $"Encoding failed, kept {name}: {outcome.EncodeError}");
    }

    /// <summary>When the window closes: cancel running encodes (each keeps its
    /// WAV) and give them a moment to remove their partial output.</summary>
    private void WaitForEncodes()
    {
        _encodeCancellation.Cancel();
        try { Task.WaitAll(_encodes.ToArray(), TimeSpan.FromSeconds(3)); }
        catch { /* reported nowhere: the window is gone */ }
    }

    private static void TryDeleteFile(string path)
    {
        try { System.IO.File.Delete(path); } catch { /* a leftover file is harmless */ }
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
