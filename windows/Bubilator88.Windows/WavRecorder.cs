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
/// host lock, so it only converts and queues the samples; a background task
/// does the file I/O. <see cref="Start"/> and <see cref="Finish"/> run on the
/// UI thread.</para>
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

    private readonly object _lock = new();
    private FileStream? _file;
    private Channel<(byte[] Buffer, int Length)>? _queue;
    private Task? _writer;
    private long _dataBytes;
    private volatile Exception? _error;

    public bool IsRecording { get; private set; }

    /// <summary>The current (or most recent) session's file.</summary>
    public string? OutputPath { get; private set; }

    /// <summary>Why the most recent session's file stops early, or null when
    /// it holds everything. Set by <see cref="Finish"/>.</summary>
    public Exception? LastError { get; private set; }

    /// <summary>Create the session's file and start accepting samples.</summary>
    public void Start(string directory, string baseName, DateTime now)
    {
        lock (_lock)
        {
            if (IsRecording) return;
            StartFile(RecordingFiles.NewPath(directory, baseName, now, RecordingFiles.FormatWav));
        }
    }

    /// <summary>Start a session writing to <paramref name="path"/>, which must
    /// not exist yet — the intermediate WAV of an encoded recording.</summary>
    public void StartFile(string path)
    {
        lock (_lock)
        {
            if (IsRecording) return;
            Directory.CreateDirectory(Path.GetDirectoryName(path)!);
            var file = new FileStream(path, FileMode.CreateNew, FileAccess.ReadWrite, FileShare.Read,
                bufferSize: 1 << 20);
            file.Write(Header(0));
            var queue = Channel.CreateUnbounded<(byte[], int)>(
                new UnboundedChannelOptions { SingleReader = true, SingleWriter = true });
            _file = file;
            _queue = queue;
            _dataBytes = 0;
            _error = null;
            LastError = null;
            _writer = Task.Run(() => DrainQueueAsync(file, queue.Reader));
            OutputPath = path;
            IsRecording = true;
        }
    }

    /// <summary>Queue interleaved stereo samples (−1…1, clamped) for the file.
    /// Does nothing when not recording or after a write error, which
    /// <see cref="Finish"/> reports.</summary>
    public void Write(ReadOnlySpan<float> samples)
    {
        lock (_lock)
        {
            if (_queue is null || _error is not null) return;
            int pairs = samples.Length / Channels;
            long room = (MaxDataBytes - _dataBytes) / BlockAlign;
            if (pairs > room) pairs = (int)room;
            if (pairs <= 0) return;

            int bytes = pairs * BlockAlign;
            byte[] buffer = ArrayPool<byte>.Shared.Rent(bytes);
            for (int i = 0; i < pairs * Channels; i++)
            {
                float v = Math.Clamp(samples[i], -1f, 1f);
                BinaryPrimitives.WriteInt16LittleEndian(buffer.AsSpan(i * BytesPerSample),
                    (short)MathF.Round(v * short.MaxValue));
            }
            _queue.Writer.TryWrite((buffer, bytes));
            _dataBytes += bytes;
        }
    }

    private async Task DrainQueueAsync(FileStream file, ChannelReader<(byte[] Buffer, int Length)> reader)
    {
        await foreach (var (buffer, length) in reader.ReadAllAsync().ConfigureAwait(false))
        {
            try
            {
                if (_error is null) file.Write(buffer, 0, length);
            }
            catch (Exception ex) { _error = ex; }
            finally { ArrayPool<byte>.Shared.Return(buffer); }
        }
    }

    /// <summary>End the session: write out the queued samples, fill in the
    /// header's sizes and close the file. Returns the file. When writing failed
    /// it still holds what was written before the error, with a header that
    /// matches, and <see cref="LastError"/> says why.</summary>
    public string? Finish()
    {
        lock (_lock)
        {
            if (!IsRecording || _file is null || _queue is null || _writer is null) return null;
            IsRecording = false;
            var file = _file;
            _file = null;
            _queue.Writer.Complete();
            _queue = null;
            _writer.GetAwaiter().GetResult();
            _writer = null;
            try
            {
                // After a write error the file may hold less than was queued.
                long written = Math.Min(_dataBytes, (file.Length - HeaderSize) / BlockAlign * BlockAlign);
                file.Position = 0;
                file.Write(Header(Math.Max(0, written)));
                file.Flush(flushToDisk: true);
            }
            catch (Exception ex) { _error ??= ex; }
            finally { file.Dispose(); }
            LastError = _error;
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
