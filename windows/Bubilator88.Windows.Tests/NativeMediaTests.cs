using System;
using System.Buffers.Binary;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json;
using System.Threading.Tasks;
using Xunit;

namespace Bubilator88.Windows
{
    // Only native context lifetime is supplied by this harness. All disk,
    // protection, state serialization and section methods are source-linked
    // from the production EmulatorHost.Media.cs, without audio/WinUI services.
    internal sealed unsafe partial class EmulatorHost : IDisposable
    {
        public readonly object SyncRoot = new();
        private IntPtr _handle = NativeApi.b88_create();
        public void Dispose() => NativeApi.b88_destroy(_handle);
        public IntPtr HandleForTests => _handle;
    }
}

namespace Bubilator88.Windows.Tests
{
    internal static class NativeMcpLibrary
    {
        private static readonly object Gate = new();
        private static bool _initialized;
        public static void Initialize()
        {
            lock (Gate)
            {
                if (_initialized) return;
                string? path = Environment.GetEnvironmentVariable("B88_MCP_TEST_DLL");
                if (string.IsNullOrWhiteSpace(path)) return;
                IntPtr library = NativeLibrary.Load(path);
                NativeLibrary.SetDllImportResolver(typeof(NativeApi).Assembly,
                    (name, _, _) => name == "Bubilator88C" ? library : IntPtr.Zero);
                _initialized = true;
            }
        }
    }

    public sealed class NativeMediaTests
    {
        static NativeMediaTests() => NativeMcpLibrary.Initialize();

        [NativeMcpFact]
        public void MouseExports_AcceptMovementButtonsAndBothModes()
        {
            IntPtr handle = NativeApi.b88_create();
            Assert.NotEqual(IntPtr.Zero, handle);
            try
            {
                NativeApi.b88_set_mouse_enabled(handle, 1);
                NativeApi.b88_set_mouse_joystick_mode(handle, 0);
                NativeApi.b88_move_mouse(handle, 12, -7);
                NativeApi.b88_set_mouse_buttons(handle, 1, 1);
                NativeApi.b88_set_mouse_buttons(handle, 0, 0);
                NativeApi.b88_set_mouse_joystick_mode(handle, 1);
                NativeApi.b88_move_mouse(handle, -5, 3);
                NativeApi.b88_set_mouse_enabled(handle, 0);
            }
            finally { NativeApi.b88_destroy(handle); }
        }

        /// <summary>The core holds a disk put in over another for a moment before
        /// it is seated; a reset right after the mount must still boot from it.</summary>
        [NativeMcpFact]
        public void Configure_RightAfterSwappingDisks_BootsFromTheNewDisk()
        {
            using var host = new EmulatorHost();
            using var resource = typeof(NativeMediaTests).Assembly
                .GetManifestResourceStream("Bubilator88.BlankDisks.2DD-basic.d88.gz")!;
            using var gzip = new System.IO.Compression.GZipStream(resource, System.IO.Compression.CompressionMode.Decompress);
            using var buffer = new MemoryStream();
            gzip.CopyTo(buffer);
            byte[] disk = buffer.ToArray();
            bool BootsFromRom() => (NativeApi.b88_get_dipsw2(host.HandleForTests) & NativeApi.DipSw2_RomBoot) != 0;
            void Configure(LaunchBootStrap? strap = null) =>
                host.Configure(true, NativeApi.DipSw1_N88, NativeApi.DipSw2_V2, preserveRam: true, bootStrap: strap);

            Configure();
            Assert.True(BootsFromRom());   // no disk

            Assert.True(host.MountDisk(0, disk) > 0);
            Configure();
            Assert.False(BootsFromRom());

            for (int i = 0; i < 3; i++) NativeApi.b88_run_frame(host.HandleForTests);
            Assert.True(host.MountDisk(0, disk) > 0);   // over the disk that is in
            Configure();
            Assert.False(BootsFromRom());

            Configure(LaunchBootStrap.Rom);
            Assert.True(BootsFromRom());
        }

        [NativeMcpFact]
        public void Vgm_StopReturnsAFileWithTheGameNameOnlyWhileLogging()
        {
            using var host = new EmulatorHost();
            Assert.Null(host.StopVgm("Unused"));

            host.StartVgm();
            for (int i = 0; i < 3; i++) NativeApi.b88_run_frame(host.HandleForTests);
            byte[] file = host.StopVgm("ザナドゥ")!;
            Assert.NotNull(file);
            Assert.Equal("Vgm "u8.ToArray(), file[..4]);
            Assert.Equal(file.Length - 4, BinaryPrimitives.ReadInt32LittleEndian(file.AsSpan(0x04)));
            int gd3 = 0x14 + BinaryPrimitives.ReadInt32LittleEndian(file.AsSpan(0x14));
            Assert.Equal("Gd3 "u8.ToArray(), file[gd3..(gd3 + 4)]);
            Assert.Contains("ザナドゥ", Encoding.Unicode.GetString(file, gd3 + 12, file.Length - gd3 - 12));

            // The session ended with the stop.
            Assert.Null(host.StopVgm("Unused"));
        }

        [NativeMcpFact]
        public void BlankDisk_AllFormats_CanMountSaveRestoreAndWriteBackWithCore()
        {
            foreach (var type in new[] { BlankDiskType.TwoD, BlankDiskType.TwoDD, BlankDiskType.TwoHD })
            foreach (bool basic in new[] { false, true })
            {
                using var host = new EmulatorHost();
                byte[] image = BlankDiskCreation.CreateImage(type, "SAVE", basic);
                Assert.Equal(1, host.ProbeDisk(image, out var images));
                Assert.Equal("SAVE", Assert.Single(images).Name);
                Assert.Equal(type switch { BlankDiskType.TwoD => "2D", BlankDiskType.TwoDD => "2DD", _ => "2HD" }, images[0].Type);
                Assert.Equal(1, host.MountDisk(0, image));
                Assert.False(host.IsWriteProtected(0));
                Assert.True(host.LoadState(host.SaveState()));
                host.MarkDiskDirty(0);
                Assert.Equal(image, host.TakeDirtyDisk(0));
            }
        }

        [NativeMcpFact]
        public void DirtyDiskSnapshot_AtomicTakeAndRetry_PreservesSelectedBank()
        {
            using var host = new EmulatorHost();
            byte[] first = new byte[0x2b0];
            byte[] second = new byte[0x2b0];
            first[0] = (byte)'A';
            second[0] = (byte)'B';
            BinaryPrimitives.WriteInt32LittleEndian(first.AsSpan(0x1c), first.Length);
            BinaryPrimitives.WriteInt32LittleEndian(second.AsSpan(0x1c), second.Length);
            byte[] multi = new byte[first.Length + second.Length];
            first.CopyTo(multi, 0);
            second.CopyTo(multi, first.Length);
            Assert.Equal(2, host.MountDisk(0, multi, 1));
            Assert.Null(host.TakeDirtyDisk(0));
            host.MarkDiskDirty(0);
            byte[] snapshot = Assert.IsType<byte[]>(host.TakeDirtyDisk(0));
            Assert.Equal(second, snapshot);
            Assert.Null(host.TakeDirtyDisk(0));
            host.MarkDiskDirty(0);
            Assert.Equal(snapshot, host.TakeDirtyDisk(0));
            Assert.Equal(0, host.TakeDiskWritten());
        }

        [NativeMcpFact]
        public async Task DirtyDiskSnapshot_ConcurrentDrives_DoNotExchangeSharedNativeBlobs()
        {
            using var host = new EmulatorHost();
            byte[][] banks = { new byte[0x2b0], new byte[0x2b0] };
            for (int drive = 0; drive < 2; drive++)
            {
                banks[drive][0] = (byte)('A' + drive);
                BinaryPrimitives.WriteInt32LittleEndian(banks[drive].AsSpan(0x1c), banks[drive].Length);
                Assert.Equal(1, host.MountDisk(drive, banks[drive]));
            }
            Task Snapshot(int drive) => Task.Run(() =>
            {
                for (int i = 0; i < 100; i++)
                {
                    host.MarkDiskDirty(drive);
                    Assert.Equal(banks[drive], host.TakeDirtyDisk(drive));
                }
            });
            await Task.WhenAll(Snapshot(0), Snapshot(1));
        }

        [NativeMcpFact]
        public async Task ProtectedMount_ConcurrentObserversNeverSeeWritableDisk()
        {
            using var host = new EmulatorHost();
            byte[] image = new byte[0x2b0];
            BinaryPrimitives.WriteInt32LittleEndian(image.AsSpan(0x1c), image.Length);
            Assert.Equal(1, host.MountDiskProtected(0, image, 0, true));
            var reader = Task.Run(() =>
            {
                for (int i = 0; i < 1000; i++)
                    lock (host.SyncRoot)
                        if (host.HasDisk(0)) Assert.True(host.IsWriteProtected(0));
            });
            try
            {
                for (int i = 0; i < 1000; i++) Assert.Equal(1, host.MountDiskProtected(0, image, 0, true));
            }
            finally { await reader; }
        }

        [NativeMcpFact]
        public void SingleFileState_EmbeddedMetadataAndThumbnailOverrideLegacySidecars()
        {
            string directory = Path.Combine(Path.GetTempPath(), "b88-state-" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(directory);
            string path = Path.Combine(directory, "state.b88s");
            using var host = new EmulatorHost();
            try
            {
                var metadata = new WinSaveMeta { BootModeIndex = 1, Clock8MHz = true, MonitorType = 0 };
                byte[] png = StateSections.EncodeThumbnail(new byte[640 * 400 * 4]);
                byte[] blob = host.SaveState(metadata, png);
                AtomicStateFile.Write(path, blob);
                File.WriteAllText(Path.ChangeExtension(path, ".meta.json"), JsonSerializer.Serialize(new WinSaveMeta { BootModeIndex = 3 }));
                File.WriteAllText(Path.ChangeExtension(path, ".thumb.png"), "stale preview");
                byte[] copiedFile = File.ReadAllBytes(path);
                Assert.Equal(1, StateSections.ReadMetadata(copiedFile, path)!.BootModeIndex);
                Assert.Equal(0, StateSections.ReadMetadata(copiedFile, path)!.MonitorType);
                Assert.Equal(png, StateSections.ReadThumbnail(copiedFile, path));
                Assert.True(host.LoadState(copiedFile));
                Assert.Contains("\"bootMode\":\"n88-v1h\"", Encoding.UTF8.GetString(StateSections.Read(copiedFile, StateSections.AppMeta)!));
            }
            finally { Directory.Delete(directory, recursive: true); }
        }

        [NativeMcpFact]
        public void LegacyState_ReadsWindowsMetadataAndThumbnailSidecars()
        {
            string directory = Path.Combine(Path.GetTempPath(), "b88-state-" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(directory);
            string path = Path.Combine(directory, "state.b88s");
            using var host = new EmulatorHost();
            try
            {
                byte[] blob = host.SaveState();
                File.WriteAllBytes(path, blob);
                File.WriteAllText(Path.ChangeExtension(path, ".meta.json"), JsonSerializer.Serialize(new WinSaveMeta { BootModeIndex = 2 }));
                byte[] png = { 1, 2, 3 };
                File.WriteAllBytes(Path.ChangeExtension(path, ".thumb.png"), png);
                Assert.Equal(2, StateSections.ReadMetadata(blob, path)!.BootModeIndex);
                Assert.Equal(png, StateSections.ReadThumbnail(blob, path));
                Assert.True(host.LoadState(blob));
            }
            finally { Directory.Delete(directory, recursive: true); }
        }
    }
}
