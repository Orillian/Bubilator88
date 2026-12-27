using System;
using System.Collections.Generic;
using System.Linq;
using Bubilator88.Windows;
using Xunit;

namespace Bubilator88.Windows.Tests;

public class AudioPacingTests
{
    private const int Slices = 4;

    /// The output: a fixed number of buffers, played in order.
    private sealed class Output
    {
        private readonly LinkedList<int> _buffers = new();
        public int Dropped { get; private set; }
        public int Queued => _buffers.Sum();

        public void Submit(int pairs)
        {
            if (_buffers.Count < AudioPacing.BufferCount) _buffers.AddLast(pairs);
            else Dropped++;
        }

        public void Play(int pairs)
        {
            while (pairs > 0 && _buffers.First is { } first)
            {
                if (first.Value > pairs) { first.Value -= pairs; return; }
                pairs -= first.Value;
                _buffers.RemoveFirst();
            }
        }
    }

    /// x1 play, starting from a queue of whole frames (as a load fast forward or
    /// x2 and up leave it) or of slices: nothing may be dropped for lack of a
    /// buffer, whatever the latency and the frame rate (55.4 / 62.4Hz).
    [Theory]
    [InlineData(20)]
    [InlineData(100)]
    [InlineData(200)]
    [InlineData(300)]
    [InlineData(500)]
    public void NormalPlay_NeverRunsOutOfBuffers(int latencyMs)
    {
        foreach (int frame in new[] { 706, 796 })
        foreach (bool wholeFrames in new[] { true, false })
        {
            var output = new Output();
            int piece = wholeFrames ? frame : frame / Slices;
            // Two frames past the target, as the end of a load can leave it.
            int start = 44100 * latencyMs / 1000 + 2 * frame;
            if (!wholeFrames) start = Math.Min(start, frame / Slices * (AudioPacing.BufferCount - Slices));
            for (int queued = 0; queued < start; queued += piece) output.Submit(piece);

            int pending = 0;
            for (int tick = 1; tick <= 2000; tick++)
            {
                pending += frame / Slices;
                if (tick % Slices == 0 || AudioPacing.CanSubmitSlices(output.Queued, frame, Slices))
                {
                    output.Submit(pending);
                    pending = 0;
                }
                // Out of step with the slices, and the queue drains a little.
                output.Play(frame / Slices + (tick % 3 == 0 ? 1 : 0));
            }
            Assert.Equal(0, output.Dropped);
        }
    }

    [Fact]
    public void ShortQueue_KeepsSlices()
    {
        Assert.True(AudioPacing.CanSubmitSlices(44100 * 20 / 1000, 796, Slices));
        Assert.True(AudioPacing.CanSubmitSlices(44100 * 200 / 1000, 796, Slices));
        Assert.False(AudioPacing.CanSubmitSlices(44100 * 500 / 1000, 796, Slices));
    }
}
