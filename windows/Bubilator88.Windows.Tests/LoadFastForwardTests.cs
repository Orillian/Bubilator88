using System;
using System.Diagnostics;
using System.Threading;
using Bubilator88.Windows;
using Xunit;

namespace Bubilator88.Windows.Tests;

/// <summary>The same cases as the macOS <c>LoadFastForwardTests</c>.</summary>
public class LoadFastForwardTests
{
    private static readonly float[] Sound = { 0f, 0f, 0.1f, 0.1f };
    // Silence is a constant level, not zero: a chip can rest away from it.
    private static readonly float[] Silence = { 0.5f, 0.5f, 0.5f, 0.5f };

    /// Feeds the detector one loop tick at a time, the way the emulation loop
    /// does: one machine frame normally, Speed frames while it is active.
    private sealed class Feed
    {
        public readonly LoadFastForward Detector = new();
        public readonly byte[] Picture = new byte[640 * 400 * 4];
        public int Frame;

        public void Change(int pixels)
        {
            for (int i = 0; i < pixels; i++) Picture[i * 4]++;
        }

        /// Runs machine frames; returns how many of them ran fast.
        public int Run(int frames, int? diskEvery = 20, bool adpcm = false,
                       Func<int, int>? changedPixels = null, bool sound = false)
        {
            int fast = 0;
            int end = Frame + frames;
            while (Frame < end)
            {
                int batch = Detector.IsActive ? LoadFastForward.Speed : 1;
                for (int i = 0; i < batch; i++)
                {
                    Frame++;
                    if (batch > 1) fast++;
                    Change(changedPixels?.Invoke(Frame) ?? 0);
                    Detector.NoteAudio(sound ? Sound : Silence);
                    Detector.NoteFrames(1, diskEvery is { } n && Frame % n == 0, adpcm);
                    if (batch > 1 && !Detector.IsActive) break;
                }
                Detector.NotePicture(Picture);
            }
            return fast;
        }
    }

    private static Feed Loading()
    {
        var feed = new Feed();
        feed.Run(200);
        Assert.True(feed.Detector.IsActive);
        return feed;
    }

    [Fact]
    public void SilentStillLoad_IsSkipped()
    {
        var feed = new Feed();
        Assert.Equal(0, feed.Run(LoadFastForward.QuietFrames));
        Assert.True(feed.Run(600) > 500);
    }

    [Fact]
    public void WithoutTheDisk_NothingHappens() => Assert.Equal(0, new Feed().Run(600, diskEvery: null));

    /// A single read, as an autosave or a drive check makes.
    [Fact]
    public void OneRead_IsNotALoad() => Assert.Equal(0, new Feed().Run(170, diskEvery: 100));

    /// A dozen sectors in a row and then nothing, as a small save makes.
    [Fact]
    public void ShortBurst_IsNotALoad()
    {
        var feed = new Feed();
        feed.Run(120, diskEvery: null);
        Assert.Equal(0, feed.Run(12, diskEvery: 1) + feed.Run(300, diskEvery: null));
    }

    /// Streaming from disk while music or speech plays.
    [Fact]
    public void Sound_KeepsNormalSpeed() => Assert.Equal(0, new Feed().Run(600, adpcm: true, sound: true));

    [Fact]
    public void MovingPicture_KeepsNormalSpeed()
        => Assert.Equal(0, new Feed().Run(600, changedPixels: f => f % 2 == 0 ? 4000 : 0));

    [Fact]
    public void Sound_StopsItWithinTheSameFrame()
    {
        var feed = Loading();
        feed.Detector.NoteAudio(Sound);
        feed.Detector.NoteFrames(1, diskRead: true, adpcmLoad: false);
        Assert.False(feed.Detector.IsActive);
    }

    [Fact]
    public void PictureChange_StopsIt()
    {
        var feed = Loading();
        feed.Change(1);
        feed.Detector.NotePicture(feed.Picture);
        Assert.False(feed.Detector.IsActive);
    }

    [Fact]
    public void DiskFallingSilent_StopsIt()
    {
        var feed = Loading();
        feed.Run(LoadFastForward.DiskGapFrames + LoadFastForward.Speed, diskEvery: null);
        Assert.False(feed.Detector.IsActive);
    }

    [Fact]
    public void Input_StopsItForAWhile()
    {
        var feed = Loading();
        feed.Detector.NoteInput();
        Assert.False(feed.Detector.IsActive);
        Assert.Equal(0, feed.Run(LoadFastForward.QuietFrames - 1));
        Assert.True(feed.Run(100) > 0);
    }

    /// Onryo Senki blinks a small sign, about twice a second, while it loads
    /// its samples.
    [Fact]
    public void BlinkingSign_IsIgnoredOnlyWhileSamplesLoad()
    {
        static int Blink(int frame) => frame % 28 == 0 ? 328 : 0;
        Assert.True(new Feed().Run(900, adpcm: true, changedPixels: Blink) > 700);
        Assert.Equal(0, new Feed().Run(900, changedPixels: Blink));
    }

    [Fact]
    public void TypedText_IsMovementEvenWhileSamplesLoad()
    {
        var feed = new Feed();
        feed.Run(200, adpcm: true);
        Assert.True(feed.Detector.IsActive);
        feed.Run(120, adpcm: true, changedPixels: _ => 40);
        Assert.False(feed.Detector.IsActive);

        var slow = new Feed();
        slow.Run(200, adpcm: true, changedPixels: f => f % 7 == 0 ? 40 : 0);
        Assert.False(slow.Detector.IsActive);
    }

    [Fact]
    public void Reset_StopsItAndStartsOver()
    {
        var feed = Loading();
        feed.Detector.Reset();
        Assert.False(feed.Detector.IsActive);
        Assert.Equal(0, feed.Run(LoadFastForward.QuietFrames - 1));
    }
}

public class EmulationLoopBacklogTests
{
    /// A load fast forward can take longer than its tick. What it fell behind
    /// must not be replayed once the game is back to normal speed. Counted
    /// against the time that really passed, so a busy machine cannot fail it.
    [Fact]
    public void DroppedBacklog_IsNotReplayed()
    {
        const double interval = 0.02;
        int count = 0, stepMs = 40;
        using var behind = new ManualResetEventSlim();
        EmulationLoop? loop = null;
        int before = 0;
        long droppedAt = 0;
        loop = new EmulationLoop(_ =>
        {
            if (stepMs > 0) Thread.Sleep(stepMs);
            if (Interlocked.Increment(ref count) != 15) return; // about 0.3s behind
            stepMs = 0;
            loop!.DropBacklog();
            before = count;
            droppedAt = Stopwatch.GetTimestamp();
            behind.Set();
        });
        using (loop)
        {
            loop.SetTickInterval(interval);
            loop.Start();
            Assert.True(behind.Wait(TimeSpan.FromSeconds(10)));
            Thread.Sleep(100);
            int ran = Volatile.Read(ref count) - before;
            double due = Stopwatch.GetElapsedTime(droppedAt).TotalSeconds / interval;
            Assert.True(ran <= due + 2, $"{ran} ticks where {due:0.0} were due");
        }
    }
}
