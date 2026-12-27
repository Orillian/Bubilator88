namespace Bubilator88.Windows;

/// <summary>
/// Fits the audio queue into the output's fixed number of buffers. What is
/// submitted while none is free is dropped, so the queue must never need more
/// than there are.
/// </summary>
internal static class AudioPacing
{
    /// <summary>Buffers the output has. XAudio2 takes at most 64 per source voice
    /// (XAUDIO2_MAX_QUEUED_BUFFERS).</summary>
    public const int BufferCount = 60;

    /// <summary>
    /// Whether x1 play can go on submitting every slice of a frame by itself.
    ///
    /// Slices are what lets a short queue hold, but 60 of them are only about
    /// 270ms, less than the longest latency setting (500ms). With a queue that
    /// long the pieces no longer matter, so whole frames are submitted instead.
    /// One frame's worth of buffers is kept free for the pieces that a change
    /// between the two, or a partly played buffer, leaves behind.
    /// </summary>
    public static bool CanSubmitSlices(int queuedPairs, int framePairs, int slicesPerFrame)
        => queuedPairs + framePairs < framePairs / slicesPerFrame * BufferCount;
}
