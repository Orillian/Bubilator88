using System.Collections.Generic;
using Windows.Devices.Enumeration;
using Windows.Media.Devices;

namespace Bubilator88.Windows;

/// <summary>One selectable audio output device for the FDD Sound "Output Device" picker.</summary>
internal readonly record struct AudioDeviceInfo(string Id, string Name)
{
    /// Follow the system's default output device — mirrors macOS's
    /// AudioDeviceInfo.systemDefault (uid = "").
    public static AudioDeviceInfo SystemDefault => new("", "System Default");
}

/// <summary>
/// Enumerates WASAPI render (output) endpoints — the Windows analogue of
/// macOS's AudioDeviceList.swift (CoreAudio device enumeration). `Id` is the
/// same device-identifier string XAudio2's `CreateMasteringVoice(szDeviceId:)`
/// accepts, so a selection here can be handed straight to <see cref="FddSound"/>.
/// </summary>
internal static class AudioDeviceList
{
    /// Active output devices. First entry is always <see cref="AudioDeviceInfo.SystemDefault"/>.
    public static List<AudioDeviceInfo> OutputDevices()
    {
        var result = new List<AudioDeviceInfo> { AudioDeviceInfo.SystemDefault };
        try
        {
            // WinRT enumeration (NativeAOT cannot use NAudio's classic COM interop); the
            // completion handler runs on the thread pool, so waiting here cannot deadlock the UI.
            using var done = new System.Threading.ManualResetEventSlim();
            var op = DeviceInformation.FindAllAsync(MediaDevice.GetAudioRenderSelector());
            op.Completed = (_, _) => done.Set();
            done.Wait();
            var found = op.GetResults();
            foreach (var device in found)
            {
                // Id is "\\?\SWD#MMDEVAPI#{0.0.0.00000000}.{guid}#{interface}"; XAudio2 wants the middle part.
                string[] parts = device.Id.Split('#');
                string id = parts.Length >= 3 && parts[1].Equals("MMDEVAPI", System.StringComparison.OrdinalIgnoreCase) ? parts[2] : device.Id;
                result.Add(new AudioDeviceInfo(id, device.Name));
            }
        }
        catch
        {
            // Device enumeration failed (no audio subsystem, permissions, etc.)
            // — fall back to System Default only, matching macOS's empty-array
            // fallback in AudioDeviceList.outputDevices().
        }
        return result;
    }
}
