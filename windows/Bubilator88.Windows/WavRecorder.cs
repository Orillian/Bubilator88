using System;
using System.Buffers;
using System.Buffers.Binary;
using System.IO;
using System.Threading;
using System.Threading.Channels;
using System.Threading.Tasks;

namespace Bubilator88.Windows;

/// <summary>
/// An audio recording session: the stereo mix the core produces, written as a
/// 16-bit PCM 44.1 kHz WAV file — the format and channel layout macOS
/// <c>AudioRecorder</c> writes for WAV in Stereo mode.
///
/// <para>Samples come from <see cref="EmulatorHost"/>'s audio drain, so the
/// recording follows emulated time rather than the wall clock: unlike macOS,
/// which samples the output and needs x1 speed, a recording made while
/// fast-forwarding plays back at normal speed, and paused time is absent. The
/// drain runs after <c>b88_audio_rate_control</c>, which retunes the sound
/// clock by up to ±0.5% to keep the output queue level, so a recording can be
/// that much off speed and pitch — most often while fast-forwarding, when the
/// queue stays full.</para>
///
/// <para><see cref="Write"/> runs on the emulation thread while it holds the
/// host lock, so it only converts and queues the samples. A background task
/// owns the file: it writes, and when the queue completes it fills in the
/// header and closes the file. <see cref="Start"/> and <see cref="Finish"/>
/// run on the UI thread.</para>
///
/// <para>Failures end the recording early instead of being worked around: a
/// write error stops the writing, and audio that would queue past
/// <see cref="MaxQueuedBytes"/> is dropped. The file keeps what was written,
/// with a header that matches.</para>
/// </summary>
internal sealed class WavRecorder
{
    public const int SampleRate = 44100;
    public const int Channels = 2;
    private const int BytesPerSample = 2;
    private const int BlockAlign = Channels * BytesPerSample;
    private const int HeaderSize = 44;

    /// <summary>RIFF sizes are 32-bit; samples past this are dropped (about
    /// 6.7 hours) rather than writing a file no player can read.</summary>
    private const long MaxDataBytes = (uint.MaxValue - HeaderSize) / BlockAlign * BlockAlign;

    /// <summary>The most audio that may wait in memory for the disk — about six
    /// minutes. Past it the recording stops taking samples.</summary>
    internal const long MaxQueuedBytes = 64L << 20;

    /// <summary>How long <see cref="Finish"/> waits for the file to be closed.
    /// A folder that does not respond (a stalled network share) must not hang
    /// the UI; the file is then left as the writer leaves it.</summary>
    private static readonly TimeSpan FinishTimeout = TimeSpan.FromSeconds(5);

    /// <summary>How much queued audio the writer gathers into one file write.</summary>
    private const int WriteChunkBytes = 256 << 10;

    private readonly object _lock = new();
    private Channel<(byte[] Buffer, int Length)>? _queue;
    private Task<Exception?>? _writer;
    private long _dataBytes;      // accepted by Write
    private long _queuedBytes;    // accepted but not yet written; Interlocked
    private bool _overflowed;

    public bool IsRecording { get; private set; }

    /// <summary>The current (or most recent) session's file.</summary>
    public string? OutputPath { get; private set; }

    /// <summary>Why the most recent session's file stops early or may be
    /// incomplete, or null when it holds everything. Set by <see cref="Finish"/>.</summary>
    public Exception? LastError { get; private set; }

    /// <summary>Create the session's file and start accepting samples. With
    /// <paramref name="encodedExtension"/>, the name is also free for the file
    /// the WAV will be encoded to.</summary>
    public void Start(string directory, string baseName, DateTime now, string? encodedExtension = null)
    {
        lock (_lock)
        {
            if (IsRecording) return;
            string path = RecordingFiles.NewPath(directory, baseName, now, RecordingFiles.FormatWav, encodedExtension);
            // Unbuffered: the writer batches writes itself, so a failed write
            // leaves nothing in a FileStream buffer to fail again on close.
            var file = new FileStream(path, FileMode.CreateNew, FileAccess.ReadWrite, FileShare.Read,
                bufferSize: 0);
            try { file.Write(Header(0)); }
            catch { file.Dispose(); throw; }
            // From here the writer task owns the file and closes it.
            var queue = Channel.CreateUnbounded<(byte[], int)>(
                new UnboundedChannelOptions { SingleReader = true, SingleWriter = true });
            _queue = queue;
            _dataBytes = 0;
            _queuedBytes = 0;
            _overflowed = false;
            LastError = null;
            _writer = Task.Run(() => WriteFileAsync(file, queue.Reader));
            OutputPath = path;
            IsRecording = true;
        }
    }

    /// <summary>Queue interleaved stereo samples (−1…1, clamped) for the file.
    /// Does nothing when not recording or once the queue has overflowed.</summary>
    public void Write(ReadOnlySpan<float> samples)
    {
        lock (_lock)
        {
            if (_queue is null || _overflowed) return;
            int pairs = samples.Length / Channels;
            long room = (MaxDataBytes - _dataBytes) / BlockAlign;
            if (pairs > room) pairs = (int)room;
            if (pairs <= 0) return;

            int bytes = pairs * BlockAlign;
            if (Interlocked.Read(ref _queuedBytes) + bytes > MaxQueuedBytes)
            {
                _overflowed = true;
                return;
            }
            byte[] buffer = ArrayPool<byte>.Shared.Rent(bytes);
            for (int i = 0; i < pairs * Channels; i++)
            {
                float v = Math.Clamp(samples[i], -1f, 1f);
                BinaryPrimitives.WriteInt16LittleEndian(buffer.AsSpan(i * BytesPerSample),
                    (short)MathF.Round(v * short.MaxValue));
            }
            Interlocked.Add(ref _queuedBytes, bytes);
            _queue.Writer.TryWrite((buffer, bytes));
            _dataBytes += bytes;
        }
    }

    /// <summary>The writer task: writes queued audio in chunks until the first
    /// error, then — once the queue completes — sizes the header by what
    /// reached the file and closes it. Returns the first error, if any.</summary>
    private async Task<Exception?> WriteFileAsync(FileStream file, ChannelReader<(byte[] Buffer, int Length)> reader)
    {
        Exception? error = null;
        try
        {
            using (file)
            {
                long written = 0;
                byte[] chunk = new byte[WriteChunkBytes];
                while (await reader.WaitToReadAsync().ConfigureAwait(false))
                {
                    int filled = 0;
                    while (reader.TryPeek(out var next) && (filled == 0 || filled + next.Length <= chunk.Length))
                    {
                        reader.TryRead(out var item);
                        if (item.Length > chunk.Length) chunk = new byte[item.Length];
                        Buffer.BlockCopy(item.Buffer, 0, chunk, filled, item.Length);
                        filled += item.Length;
                        Interlocked.Add(ref _queuedBytes, -item.Length);
                        ArrayPool<byte>.Shared.Return(item.Buffer);
                    }
                    if (error is not null || filled == 0) continue;
                    try
                    {
                        file.Write(chunk, 0, filled);
                        written += filled;
                    }
                    catch (Exception ex) { error = ex; } // keep draining, stop writing
                }
                // Cut off a partly written chunk and rewrite the header in place,
                // which needs no new space, so it works on a full disk too.
                file.SetLength(HeaderSize + written);
                file.Position = 0;
                file.Write(Header(written));
            }
        }
        catch (Exception ex) { error ??= ex; }
        return error;
    }

    /// <summary>End the session: let the writer finish the file, waiting at
    /// most <see cref="FinishTimeout"/>. Returns the file, or null when not
    /// recording. <see cref="LastError"/> says why the file stops early, or
    /// that it may still be incomplete because the wait timed out.</summary>
    public string? Finish()
    {
        lock (_lock)
        {
            if (!IsRecording || _queue is null || _writer is null) return null;
            IsRecording = false;
            _queue.Writer.Complete();
            _queue = null;
            var writer = _writer;
            _writer = null;
            if (!writer.Wait(FinishTimeout))
                LastError = new IOException("The recording folder is not responding; the file may be incomplete.");
            else
                LastError = writer.Result
                    ?? (_overflowed ? new IOException("The recording folder could not keep up with the audio.") : null);
            return OutputPath;
        }
    }

    /// <summary>The 44-byte canonical WAV header for <paramref name="dataBytes"/> of PCM.</summary>
    internal static byte[] Header(long dataBytes)
    {
        var h = new byte[HeaderSize];
        var s = h.AsSpan();
        "RIFF"u8.CopyTo(s);
        BinaryPrimitives.WriteUInt32LittleEndian(s[4..], (uint)(HeaderSize - 8 + dataBytes));
        "WAVE"u8.CopyTo(s[8..]);
        "fmt "u8.CopyTo(s[12..]);
        BinaryPrimitives.WriteUInt32LittleEndian(s[16..], 16);           // fmt chunk size
        BinaryPrimitives.WriteUInt16LittleEndian(s[20..], 1);            // PCM
        BinaryPrimitives.WriteUInt16LittleEndian(s[22..], Channels);
        BinaryPrimitives.WriteUInt32LittleEndian(s[24..], SampleRate);
        BinaryPrimitives.WriteUInt32LittleEndian(s[28..], SampleRate * BlockAlign);
        BinaryPrimitives.WriteUInt16LittleEndian(s[32..], BlockAlign);
        BinaryPrimitives.WriteUInt16LittleEndian(s[34..], BytesPerSample * 8);
        "data"u8.CopyTo(s[36..]);
        BinaryPrimitives.WriteUInt32LittleEndian(s[40..], (uint)dataBytes);
        return h;
    }
}
