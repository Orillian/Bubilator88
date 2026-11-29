using System;
using System.IO;
using System.Threading;
using System.Threading.Tasks;
using Windows.Media.MediaProperties;
using Windows.Media.Transcoding;
using Windows.Storage;

namespace Bubilator88.Windows;

/// <summary>
/// Turns a finished <see cref="WavRecorder"/> file into FLAC, AAC (.m4a) or
/// MP3 with the encoders Windows ships in Media Foundation, so no codec is
/// bundled. Encoding runs once the session ends rather than live, which keeps
/// the emulation thread's audio drain as cheap as a WAV recording.
///
/// <para>The WAV is recorded in the save folder and the encoded file is
/// written beside it under the same name (as <c>.part</c> until complete).
/// Success deletes the WAV; any
/// failure — a missing encoder (Windows N editions, Windows Server), a
/// cancelled encode, a name already taken — simply leaves it there.</para>
/// </summary>
internal static class AudioEncoder
{
    /// <summary>AAC bit rate. The Media Foundation AAC encoder documents 96,
    /// 128, 160 and 192 kbps, so this is its highest rather than the 256 kbps
    /// macOS writes.</summary>
    public const uint AacBitRate = 192_000;

    /// <summary>MP3 bit rate: the format's maximum.</summary>
    public const uint Mp3BitRate = 320_000;

    /// <summary>The result of <see cref="FinishAsync"/>: the file the recording
    /// ended up in, and why it is still the WAV when encoding failed.</summary>
    public readonly record struct Outcome(string Path, string? EncodeError);

    /// <summary>Encode <paramref name="wavPath"/> beside itself as
    /// <paramref name="format"/> and delete it, or keep it when that fails.</summary>
    public static async Task<Outcome> FinishAsync(string wavPath, string format,
        CancellationToken cancellation = default)
    {
        string output = Path.ChangeExtension(wavPath, RecordingFiles.Extension(format));
        // Encoded under a .part name and renamed only once complete, so an
        // encode cut short (the app closing mid-encode) never leaves a
        // truncated file under the real name.
        string partial = output + ".part";
        try
        {
            await EncodeAsync(wavPath, partial, format, cancellation).ConfigureAwait(false);
            File.Move(partial, output);
            TryDelete(wavPath);
            return new Outcome(output, null);
        }
        catch (Exception ex)
        {
            TryDelete(partial);
            return new Outcome(wavPath, ex.Message);
        }
    }

    /// <summary>Encode a 44.1 kHz stereo WAV as <paramref name="format"/>.
    /// <paramref name="outputPath"/> must not exist; it is removed again when
    /// encoding fails or is cancelled.</summary>
    public static async Task EncodeAsync(string wavPath, string outputPath, string format,
        CancellationToken cancellation = default)
    {
        MediaEncodingProfile profile = Profile(format);
        string fullOutput = Path.GetFullPath(outputPath);
        StorageFile source = await StorageFile.GetFileFromPathAsync(Path.GetFullPath(wavPath))
            .AsTask(cancellation).ConfigureAwait(false);
        StorageFolder folder = await StorageFolder.GetFolderFromPathAsync(Path.GetDirectoryName(fullOutput)!)
            .AsTask(cancellation).ConfigureAwait(false);
        StorageFile destination = await folder.CreateFileAsync(Path.GetFileName(fullOutput),
            CreationCollisionOption.FailIfExists).AsTask(cancellation).ConfigureAwait(false);
        try
        {
            var transcoder = new MediaTranscoder();
            PrepareTranscodeResult prepared = await transcoder
                .PrepareFileTranscodeAsync(source, destination, profile).AsTask(cancellation).ConfigureAwait(false);
            if (!prepared.CanTranscode)
                throw new IOException($"{format.ToUpperInvariant()} encoding is unavailable ({prepared.FailureReason})");
            await prepared.TranscodeAsync().AsTask(cancellation).ConfigureAwait(false);
        }
        catch
        {
            TryDelete(fullOutput);
            throw;
        }
    }

    /// <summary>The encoding profile for <paramref name="format"/>: the
    /// recording's own 44.1 kHz stereo, at the bit rates above (FLAC is 16-bit
    /// lossless, like the WAV).</summary>
    internal static MediaEncodingProfile Profile(string format)
    {
        const uint rate = WavRecorder.SampleRate, channels = WavRecorder.Channels;
        return format switch
        {
            RecordingFiles.FormatFlac => WithAudio(MediaEncodingProfile.CreateFlac(AudioEncodingQuality.High),
                AudioEncodingProperties.CreateFlac(rate, channels, 16)),
            RecordingFiles.FormatAac => WithAudio(MediaEncodingProfile.CreateM4a(AudioEncodingQuality.High),
                AudioEncodingProperties.CreateAac(rate, channels, AacBitRate)),
            RecordingFiles.FormatMp3 => WithAudio(MediaEncodingProfile.CreateMp3(AudioEncodingQuality.High),
                AudioEncodingProperties.CreateMp3(rate, channels, Mp3BitRate)),
            _ => throw new ArgumentException($"Not an encoded format: {format}", nameof(format)),
        };

        static MediaEncodingProfile WithAudio(MediaEncodingProfile profile, AudioEncodingProperties audio)
        {
            profile.Audio = audio;
            return profile;
        }
    }

    private static void TryDelete(string path)
    {
        try { File.Delete(path); } catch { /* a leftover file is harmless */ }
    }
}
