using System;
using System.Runtime.InteropServices;
using Microsoft.UI.Dispatching;
using WinRT.Interop;

namespace Bubilator88.Windows;

public sealed partial class MainWindow
{
    private const uint WmGetMinMaxInfo = 0x0024;
    private const uint WmEnterSizeMove = 0x0231;
    private const uint WmExitSizeMove = 0x0232;
    private const uint WmDpiChanged = 0x02E0;
    private const uint WmGetDpiScaledSize = 0x02E4;
    private const int MaxWindowExtent = 16384;

    private delegate IntPtr SubclassProc(IntPtr hwnd, uint msg, IntPtr wParam, IntPtr lParam,
                                         UIntPtr id, UIntPtr refData);

    // Held in a field: the native side keeps only the function pointer.
    private SubclassProc? _maxSizeSubclass;

    [DllImport("comctl32.dll")]
    private static extern bool SetWindowSubclass(IntPtr hwnd, SubclassProc proc, UIntPtr id, UIntPtr refData);

    [DllImport("comctl32.dll")]
    private static extern IntPtr DefSubclassProc(IntPtr hwnd, uint msg, IntPtr wParam, IntPtr lParam);

    private bool _inMoveLoop;

    [StructLayout(LayoutKind.Sequential)]
    private struct NativeSize
    {
        public int Width, Height;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct MinMaxInfo
    {
        public int ReservedX, ReservedY;
        public int MaxSizeX, MaxSizeY;
        public int MaxPositionX, MaxPositionY;
        public int MinTrackX, MinTrackY;
        public int MaxTrackX, MaxTrackY;
    }

    /// <summary>
    /// Let the window grow past the display, as the macOS window does at ×4 on a
    /// small screen (the part that does not fit is simply off-screen). Windows
    /// otherwise clamps a window to the screen size plus its borders, which
    /// letterboxes the 8:5 screen with side margins.
    /// </summary>
    private void AllowOversizeWindow()
    {
        _maxSizeSubclass = (hwnd, msg, wParam, lParam, id, refData) =>
        {
            if (msg == WmGetMinMaxInfo)
            {
                var info = Marshal.PtrToStructure<MinMaxInfo>(lParam);
                info.MaxSizeX = info.MaxTrackX = MaxWindowExtent;
                info.MaxSizeY = info.MaxTrackY = MaxWindowExtent;
                Marshal.StructureToPtr(info, lParam, false);
                return IntPtr.Zero;
            }
            if (msg == WmGetDpiScaledSize && !_fullscreen)
            {
                Marshal.StructureToPtr(WindowSizeForDpi(hwnd, (uint)wParam), lParam, false);
                return 1;
            }
            if (msg == WmEnterSizeMove) _inMoveLoop = true;
            if (msg == WmExitSizeMove) _inMoveLoop = false;
            if (msg is WmExitSizeMove or WmDpiChanged) RefitAfterMove();
            return DefSubclassProc(hwnd, msg, wParam, lParam);
        };
        SetWindowSubclass(WindowNative.GetWindowHandle(this), _maxSizeSubclass, UIntPtr.Zero, UIntPtr.Zero);
    }

    /// <summary>
    /// The window size for a monitor with another display scale. Windows would
    /// scale the whole window; only the chrome should be.
    /// </summary>
    private NativeSize WindowSizeForDpi(IntPtr hwnd, uint dpi)
    {
        double oldScale = GetDpiForWindow(hwnd) / 96.0, newScale = dpi / 96.0;
        var size = AppWindow.Size;
        var (oldW, oldH) = WindowedScreenSize(_windowScale, oldScale);
        var (newW, newH) = WindowedScreenSize(_windowScale, newScale);
        return new NativeSize
        {
            Width = newW + (int)Math.Round((size.Width - oldW) * newScale / oldScale),
            Height = newH + (int)Math.Round((size.Height - oldH) * newScale / oldScale),
        };
    }

    /// <summary>
    /// Fit the window again once a move to another monitor has settled. Windows
    /// resizes the window after the panel reports its new scale, and the panel's
    /// DIP size can end up unchanged, so no SizeChanged follows to correct it.
    /// </summary>
    private void RefitAfterMove()
        => DispatcherQueue.TryEnqueue(DispatcherQueuePriority.Low, () =>
        {
            if (_windowClosed) return;
            Root.UpdateLayout();
            FitWindowToContent();
            LayOutTranslation();
            ResizeScreenToPanel();
        });
}
