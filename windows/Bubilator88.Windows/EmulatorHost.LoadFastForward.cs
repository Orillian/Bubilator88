using System;

namespace Bubilator88.Windows;

/// <summary>What <see cref="LoadFastForward"/> sees of the machine. Everything
/// here takes <see cref="SyncRoot"/>, which is what makes the detector safe to
/// share between the emulation thread and the UI's input, reset and disk calls.</summary>
internal sealed unsafe partial class EmulatorHost
{
    private readonly LoadFastForward _load = new();
    private bool _autoFastForward;

    /// <summary>Whether to look for loads at all (the Fast Forward While Loading setting).</summary>
    public bool AutoFastForward
    {
        get { lock (SyncRoot) return _autoFastForward; }
        set
        {
            lock (SyncRoot)
            {
                _autoFastForward = value;
                _load.Reset();
            }
        }
    }

    /// <summary>The machine is only loading, so the next frames can be skipped through.</summary>
    public bool IsLoadingQuietly { get { lock (SyncRoot) return _load.IsActive; } }

    /// <summary>Start judging afresh: the machine's timeline was replaced, or
    /// something else sets the pace for now.</summary>
    public void ResetLoadFastForward() { lock (SyncRoot) _load.Reset(); }

    /// <summary>Tell the detector that <paramref name="count"/> machine frames ended.
    /// Their audio must have been taken before.</summary>
    public void NoteLoadFrames(int count, bool diskRead)
    {
        lock (SyncRoot)
        {
            // Taken even when the setting is off, so a stale write is not seen later.
            bool adpcmLoad = NativeApi.b88_adpcm_load_activity(_handle) != 0;
            if (_autoFastForward) _load.NoteFrames(count, diskRead, adpcmLoad);
        }
    }

    /// <summary>Show the detector the frame just rendered.</summary>
    public void NoteLoadPicture(ReadOnlySpan<byte> pixels)
    {
        lock (SyncRoot)
            if (_autoFastForward) _load.NotePicture(pixels);
    }

    private void NoteLoadAudio(ReadOnlySpan<float> stereo)
    {
        if (_autoFastForward) _load.NoteAudio(stereo);
    }
}
