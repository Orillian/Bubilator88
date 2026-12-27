using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

namespace Bubilator88.Windows;

/// <summary>
/// Decides when the machine is only loading, so the emulation loop can skip
/// ahead at x8 and drop back to normal by itself (mirrors the macOS
/// <c>LoadFastForward</c>; keep the numbers the same on both sides).
///
/// <para>Loading means the disk is being read while nothing happens for the
/// player: no sound, and a picture that stands still. All three have to hold
/// for <see cref="QuietFrames"/>, and any one of them ending stops the fast
/// forward. A game that streams from disk while it sings or animates is
/// therefore left alone.</para>
///
/// <para>One case is looser. While a game copies samples into the ADPCM RAM, a
/// small change now and then (a blinking "loading" sign) does not count as
/// movement. Text being typed out does: it changes the picture too often.</para>
///
/// <para>Counts are in machine frames, so the decision does not depend on how
/// fast they run. Not thread safe: <see cref="EmulatorHost"/> touches it only
/// under its lock.</para>
/// </summary>
internal sealed class LoadFastForward
{
    /// <summary>Machine frames per loop tick while active.</summary>
    public const int Speed = 8;

    /// <summary>How long the picture, the sound and the input must be quiet: 1 second.</summary>
    public const int QuietFrames = 60;

    /// <summary>Longest pause between disk reads within one load. Games decompress
    /// or move what they read in between.</summary>
    public const int DiskGapFrames = 90;

    /// <summary>How long the disk must have been read, from the first read of the
    /// load to the latest, before a fast forward starts. An autosave or a drive
    /// check is over sooner, however many sectors it takes.</summary>
    public const int MinimumLoadFrames = 45;

    /// <summary>Peak-to-peak level above which a frame has sound. Below it lies
    /// the rounding noise of a chip that is keyed off.</summary>
    public const float AudibleLevel = 0.002f;

    /// <summary>Pause between ADPCM RAM writes that still belongs to one load.</summary>
    public const int AdpcmGapFrames = 60;

    /// <summary>Largest change (pixels of 640×400) that a loading sign makes.</summary>
    public const int SmallChangePixels = 1000;

    /// <summary>Small changes allowed within <see cref="ChangeWindowFrames"/>.</summary>
    public const int MaximumSmallChanges = 12;
    public const int ChangeWindowFrames = 120;

    /// <summary>This many changed pictures in a row are movement, whatever their
    /// size. At <see cref="Speed"/> the picture is compared only once per 8
    /// frames, so counting changes alone would take too long to notice text
    /// being typed.</summary>
    public const int MovementRun = 3;

    public bool IsActive { get; private set; }

    private int _frame;
    // First and latest read of the current load.
    private int _loadStart;
    private int? _lastDisk;
    private int? _lastAdpcm;
    private int _lastSound;
    private int _lastInput;
    private int _lastMovement;
    private readonly Queue<int> _smallChanges = new();
    private int _changeRun;
    private bool _pendingSound;

    // The last picture compared, valid only while _hasPrevious.
    private byte[] _previous = Array.Empty<byte>();
    private bool _hasPrevious;

    /// <summary>Forget everything seen so far. Call when the machine's timeline is
    /// replaced (a reset, a state load, a disk change).</summary>
    public void Reset()
    {
        IsActive = false;
        _frame = _loadStart = _lastSound = _lastInput = _lastMovement = _changeRun = 0;
        _lastDisk = _lastAdpcm = null;
        _smallChanges.Clear();
        _pendingSound = false;
        _hasPrevious = false;
    }

    /// <summary>The user pressed a key or moved the mouse.</summary>
    public void NoteInput()
    {
        _lastInput = _frame;
        IsActive = false;
    }

    /// <summary>Audio the machine produced, in pieces of any size, before the
    /// <see cref="NoteFrames"/> call that ends the frame it belongs to.</summary>
    public void NoteAudio(ReadOnlySpan<float> stereo)
    {
        if (_pendingSound || stereo.IsEmpty) return;
        float low = stereo[0], high = low;
        foreach (float sample in stereo)
        {
            low = Math.Min(low, sample);
            high = Math.Max(high, sample);
        }
        _pendingSound = high - low > AudibleLevel;
    }

    /// <summary><paramref name="count"/> machine frames ended. Stops a fast forward
    /// as soon as there is sound or the disk falls silent; starting one waits for
    /// <see cref="NotePicture"/>.</summary>
    public void NoteFrames(int count, bool diskRead, bool adpcmLoad)
    {
        _frame += count;
        if (diskRead)
        {
            if (!IsDiskBusy) _loadStart = _frame;
            _lastDisk = _frame;
        }
        if (adpcmLoad) _lastAdpcm = _frame;
        if (_pendingSound) _lastSound = _frame;
        _pendingSound = false;
        if (!IsLoadingQuietly) IsActive = false;
    }

    /// <summary>
    /// The picture after the latest frame, compared with the one before it.
    ///
    /// Skipped, and taken as movement, while the disk is idle: then the answer
    /// cannot matter, and normal play does not pay for the comparison.
    /// </summary>
    public void NotePicture(ReadOnlySpan<byte> pixels)
    {
        if (!IsDiskBusy)
        {
            _hasPrevious = false;
            _lastMovement = _frame;
            IsActive = false;
            return;
        }
        NoteChange(ChangedPixels(pixels));
        IsActive = IsLoadingQuietly
            && _frame - _lastMovement >= QuietFrames
            && _frame - _lastInput >= QuietFrames
            && (_lastDisk ?? 0) - _loadStart >= MinimumLoadFrames;
    }

    private bool IsDiskBusy => _lastDisk is { } last && _frame - last < DiskGapFrames;

    private bool IsLoadingQuietly => IsDiskBusy && _frame - _lastSound >= QuietFrames;

    private void NoteChange(int pixels)
    {
        while (_smallChanges.TryPeek(out int oldest) && _frame - oldest >= ChangeWindowFrames)
            _smallChanges.Dequeue();
        if (pixels == 0)
        {
            _changeRun = 0;
            return;
        }
        _changeRun++;
        _smallChanges.Enqueue(_frame);
        bool loadingSamples = _lastAdpcm is { } last && _frame - last < AdpcmGapFrames;
        bool isLoadingSign = loadingSamples
            && pixels <= SmallChangePixels
            && _changeRun < MovementRun
            && _smallChanges.Count <= MaximumSmallChanges;
        if (!isLoadingSign) _lastMovement = _frame;
    }

    /// Pixels that differ from the previous picture, counted only until it is
    /// clear that the change is not small. The first picture counts as changed.
    private int ChangedPixels(ReadOnlySpan<byte> pixels)
    {
        if (_previous.Length != pixels.Length)
        {
            _previous = new byte[pixels.Length];
            _hasPrevious = false;
        }
        bool comparable = _hasPrevious;
        _hasPrevious = true;
        if (comparable && pixels.SequenceEqual(_previous)) return 0;

        int changed = int.MaxValue;
        if (comparable)
        {
            changed = 0;
            var a = MemoryMarshal.Cast<byte, uint>(pixels);
            var b = MemoryMarshal.Cast<byte, uint>(_previous);
            for (int i = 0; i < a.Length && changed <= SmallChangePixels; i++)
                if (a[i] != b[i]) changed++;
        }
        pixels.CopyTo(_previous);
        return changed;
    }
}
