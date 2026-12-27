namespace Bubilator88.Windows;

/// <summary>Boot configuration and the reset that applies it, apart from the
/// rendering and audio services so it can be tested against the real core DLL.</summary>
internal sealed unsafe partial class EmulatorHost
{
    /// <summary>
    /// Configure the machine and reset it, in the order of macOS
    /// <c>performReset</c> and <c>performLaunch</c>.
    /// </summary>
    /// <remarks>
    /// The boot strap (DIP SW2 bit 3) comes after the reset. A reset right after
    /// a mount finds the sub-system still holding the new disk in its swap delay:
    /// drive 0 then reads as empty, and the strap would drop to ROM BASIC. The
    /// reset seats that disk. <paramref name="bootStrap"/> forces the strap
    /// (<c>-romboot</c> / <c>-diskboot</c>); null decides it from drive 0.
    /// </remarks>
    public void Configure(bool clock8MHz, int dipSw1, int dipSw2Base, bool preserveRam = false,
                          int extRamCards = NativeApi.ExtRam_128KB,
                          int monitorType = NativeApi.Monitor24kHz, bool memoryWaitDip = false,
                          bool pcgEnabled = true, LaunchBootStrap? bootStrap = null)
    {
        lock (SyncRoot)
        {
            _load.Reset();
            NativeApi.b88_set_dipsw1(_handle, dipSw1);
            // Set before the reset: the monitor decides the CRTC's reset geometry
            // (and so the frame rate).
            NativeApi.b88_set_monitor_type(_handle, monitorType);
            NativeApi.b88_set_memory_wait_dip(_handle, memoryWaitDip ? 1 : 0);
            NativeApi.b88_set_pcg_enabled(_handle, pcgEnabled ? 1 : 0);
            // Cold reset (clear RAM) for the first boot, Power Cycle, a drop and a
            // launch; the others (Reset / boot mode / clock) preserve RAM.
            NativeApi.b88_reset(_handle, preserveRam ? 1 : 0);
            switch (bootStrap)
            {
                case LaunchBootStrap.Rom:
                    NativeApi.b88_set_dipsw2(_handle, dipSw2Base | NativeApi.DipSw2_RomBoot);
                    break;
                case LaunchBootStrap.Disk:
                    NativeApi.b88_set_dipsw2(_handle, dipSw2Base & ~NativeApi.DipSw2_RomBoot);
                    break;
                default:
                    NativeApi.b88_apply_bootstrap(_handle, dipSw2Base);
                    break;
            }
            // Set the clock AFTER reset: Machine.reset() forces clock8MHz = true,
            // so configuring the clock before the reset would be clobbered back to
            // 8 MHz.
            NativeApi.b88_set_clock_8mhz(_handle, clock8MHz ? 1 : 0);
            // Install extended RAM only when the capacity changes: installing
            // replaces the contents, which the RESET key keeps on real hardware.
            // A cold reset clears them in the core. Mirrors macOS loadROMs().
            if (NativeApi.b88_get_ext_ram_cards(_handle) != extRamCards)
                NativeApi.b88_install_ext_ram(_handle, extRamCards);
        }
    }
}
