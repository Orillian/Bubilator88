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
/// <para>An encoder can be missing (Windows N editions without the Media
/// Feature Pack, Windows Server), so a failed encode keeps the recording as a
/// WAV next to where the encoded file would have gone.</para>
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
    /// ended up in, and why it is a WAV instead when encoding failed.
    /// <paramref name="InTempFolder"/> is true when not even the WAV could be
    /// moved to the save folder (a drive that went away), so
    /// <paramref name="Path"/> is the intermediate WAV itself.</summary>
    public readonly record struct Outcome(string Path, string? EncodeError, bool InTempFolder = false);

    /// <summary>Encode <paramref name="wavPath"/> to <paramref name="outputPath"/>
    /// and delete the WAV. When encoding fails the WAV is moved beside
    /// <paramref name="outputPath"/> with a <c>.wav</c> extension instead, as
    /// when <paramref name="cancellation"/> fires; when that fails too it stays
    /// where it is. Continuations stay off the caller's thread, so a blocking
    /// wait on the UI thread (while the window closes) does not deadlock.</summary>
    public static async Task<Outcome> FinishAsync(string wavPath, string outputPath, string format,
        CancellationToken cancellation = default)
    {
        try
        {
            await EncodeAsync(wavPath, outputPath, format, cancellation).ConfigureAwait(false);
            TryDelete(wavPath);
            return new Outcome(outputPath, null);
        }
        catch (Exception ex)
        {
            try { return new Outcome(KeepAsWav(wavPath, outputPath), ex.Message); }
            catch (Exception moveError) { return new Outcome(wavPath, moveError.Message, InTempFolder: true); }
        }
    }

    /// <summary>Move <paramref name="wavPath"/> beside <paramref name="outputPath"/>
    /// under its name with a <c>.wav</c> extension (numbered when taken), and
    /// return where it went: the recording, unencoded.</summary>
    public static string KeepAsWav(string wavPath, string outputPath)
    {
        string directory = Path.GetDirectoryName(outputPath)!;
        Directory.CreateDirectory(directory);
        string kept = RecordingFiles.UnusedPath(directory,
            Path.GetFileNameWithoutExtension(outputPath), RecordingFiles.FormatWav);
        WhileInUse(() => File.Move(wavPath, kept));
        return kept;
    }

    /// <summary>Run <paramref name="action"/>, retrying for up to about two
    /// seconds while the file is in use: a cancelled transcode can hold its
    /// source and destination open for a moment after it returns.</summary>
    private static void WhileInUse(Action action)
    {
        for (int attempt = 0; ; attempt++)
        {
            try { action(); return; }
            catch (IOException ex) when (attempt < 20 && ex is not FileNotFoundException and not DirectoryNotFoundException)
            {
                Thread.Sleep(100);
            }
            catch (UnauthorizedAccessException) when (attempt < 20)
            {
                Thread.Sleep(100);
            }
        }
    }

    /// <summary>Encode a 44.1 kHz stereo WAV as <paramref name="format"/>.
    /// <paramref name="outputPath"/> must not exist; it is removed again when
    /// encoding fails or is cancelled.</summary>
    public static async Task EncodeAsync(string wavPath, string outputPath, string format,
        CancellationToken cancellation = default)
    {
        MediaEncodingProfile profile = Profile(format);
        StorageFile source = await StorageFile.GetFileFromPathAsync(Path.GetFullPath(wavPath)).AsTask().ConfigureAwait(false);
        string fullOutput = Path.GetFullPath(outputPath);
        Directory.CreateDirectory(Path.GetDirectoryName(fullOutput)!);
        StorageFolder folder = await StorageFolder.GetFolderFromPathAsync(Path.GetDirectoryName(fullOutput)!)
            .AsTask().ConfigureAwait(false);
        StorageFile destination = await folder.CreateFileAsync(Path.GetFileName(fullOutput),
            CreationCollisionOption.FailIfExists).AsTask().ConfigureAwait(false);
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
        try { WhileInUse(() => File.Delete(path)); } catch { /* a leftover file is harmless */ }
    }
}
