using System;
using System.Diagnostics;
using System.Runtime.InteropServices;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.Windows.AppLifecycle;
using WinRT.Interop;

namespace Bubilator88.Windows;

public partial class App : Application
{
    private Window? _window;
    private AppInstance? _instance;
    private DispatcherQueue? _dispatcher;

    [DllImport("user32.dll")]
    private static extern bool AllowSetForegroundWindow(uint processId);

    [DllImport("user32.dll")]
    private static extern bool SetForegroundWindow(IntPtr hwnd);

    public App()
    {
        InitializeComponent();
    }

    [DllImport("kernel32.dll")]
    private static extern bool AttachConsole(int processId);

    private const int AttachParentProcess = -1;

    protected override async void OnLaunched(LaunchActivatedEventArgs args)
    {
        // -h / -help / --help prints the usage and quits without a window, as
        // on macOS. Checked before the single-instance redirect, or a running
        // instance would just come to the front.
        if (LaunchRequest.WantsHelp(Environment.GetCommandLineArgs()))
        {
            PrintUsage();
            Exit();
            return;
        }

        // Register before constructing MainWindow: its initialization loads shared
        // settings and starts the emulator, which must only happen in one process.
        _instance = AppInstance.FindOrRegisterForKey("Bubilator88.Main");
        if (!_instance.IsCurrent)
        {
            try
            {
                // A user-initiated launch can pass its foreground permission to
                // the running instance before asking it to activate its window.
                AllowSetForegroundWindow(_instance.ProcessId);
                await _instance.RedirectActivationToAsync(AppInstance.GetCurrent().GetActivatedEventArgs());
            }
            catch (Exception ex)
            {
                Trace.TraceError($"Could not activate the existing Bubilator88 instance: {ex}");
            }
            finally
            {
                Exit();
            }
            return;
        }

        _dispatcher = DispatcherQueue.GetForCurrentThread();
        _instance.Activated += OnInstanceActivated;
        _window = new MainWindow();
        _window.Closed += (_, _) =>
        {
            _instance.Activated -= OnInstanceActivated;
            _window = null;
        };
        _window.Activate();
    }

    /// <summary>
    /// Writes the usage to standard output. A WinExe starts without a console:
    /// redirected output (<c>Bubilator88.exe --help | more</c>) is inherited
    /// as is, otherwise the text goes to the console of the shell that started
    /// the app, if there is one.
    /// </summary>
    private static void PrintUsage()
    {
        try
        {
            // Fails harmlessly without a parent console; redirected handles stay.
            AttachConsole(AttachParentProcess);
            using var stdout = new System.IO.StreamWriter(Console.OpenStandardOutput());
            stdout.Write(Environment.NewLine + LaunchRequest.UsageText.ReplaceLineEndings());
        }
        catch (Exception ex)
        {
            Trace.TraceError($"Could not print the usage: {ex}");
        }
    }

    private void OnInstanceActivated(object? sender, AppActivationArguments args)
    {
        // Redirected activations arrive on a worker thread. Queueing also lets
        // the first launch finish constructing the window before showing it.
        _dispatcher?.TryEnqueue(() =>
        {
            if (_window is null) return;
            if (_window.AppWindow.Presenter is OverlappedPresenter { State: OverlappedPresenterState.Minimized } presenter)
                presenter.Restore();
            _window.Activate();
            SetForegroundWindow(WindowNative.GetWindowHandle(_window));
        });
    }
}
