import SwiftUI
import AppKit

@main
struct Bubilator88App: App {
  @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
  @State private var viewModel = EmulatorViewModel()
  @State private var showAbout = false

  var body: some Scene {
    Window("Bubilator88", id: "main") {
      ContentView(viewModel: viewModel)
        .onAppear { appDelegate.viewModel = viewModel }
        // `.b88script` / `.d88` double-click / "Open With" arrives here for
        // both cold-launch and warm (already-running) opens. Both requests
        // run immediately if the run loop is up, otherwise defer to
        // ContentView.onAppear's consumePendingScript() / consumePendingLaunch()
        // / consumePendingCD()
        // (cold launch may fire onOpenURL before ROMs load). See AppDelegate
        // for why this lives in SwiftUI rather than application(_:open:).
        .onOpenURL { url in
          if url.scheme?.lowercased() == "bubilator88" {
            viewModel.requestLaunch(url: url)
          } else if url.pathExtension.lowercased() == "b88script" {
            viewModel.requestScriptPlayback(url: url)
          } else if url.isFileURL, ["cue", "ccd"].contains(url.pathExtension.lowercased()) {
            viewModel.requestCDMount(url: url)
          } else if url.isFileURL, url.pathExtension.lowercased() == "d88" {
            // Same path as `bubilator88://boot?arg=<file>`: validate, mount
            // (a multi-image file puts its second image in drive 1), boot.
            viewModel.requestLaunch(request: LaunchRequest(
              disks: [.init(path: url.path(percentEncoded: false))]))
          } else if url.isFileURL,
                    ["zip", "lzh", "lha", "cab", "rar", "7z"]
                      .contains(url.pathExtension.lowercased()) {
            viewModel.openArchive(url: url)
          }
        }
        .windowResizeBehavior(.disabled)
        .windowFullScreenBehavior(.enabled)
        .sheet(isPresented: $showAbout) {
          AboutView()
            .toolbar {
              ToolbarItem(placement: .confirmationAction) {
                Button("OK") { showAbout = false }
                  .keyboardShortcut(.defaultAction)
              }
            }
        }
    }
    .windowResizability(.contentSize)
    .commands {
      CommandGroup(replacing: .appInfo) {
        Button("About Bubilator88") {
          showAbout = true
        }
        Button("Check for Updates…") {
          Task { await UpdateChecker.shared.checkNow() }
        }
      }

      CommandGroup(replacing: .undoRedo) { }
      CommandGroup(replacing: .pasteboard) {
        Group {
          Button("Copy Screen") { viewModel.copyScreenshotToClipboard() }
            .keyboardShortcut("c", modifiers: .command)
          Button("Copy Text") { viewModel.copyTextToPasteboard() }
            .keyboardShortcut("c", modifiers: [.command, .shift])
        }
        .disabled(!viewModel.allows(.capture))
        Divider()
        Button("Paste Text") { viewModel.pasteTextFromPasteboard() }
          .keyboardShortcut("v", modifiers: .command)
          .disabled(!viewModel.allows(.input))
        Divider()
        Toggle("Romaji Kana Input", isOn: $viewModel.romajiInputEnabled)
          .keyboardShortcut("k", modifiers: [.command, .option])
          .disabled(!viewModel.allows(.input))
      }
      CommandGroup(replacing: .textEditing) { }

      // Grouped because a commands builder takes at most ten children on
      // older toolchains.
      Group {
        FileCommands(viewModel: viewModel)
        EmulatorCommands(viewModel: viewModel)
        ViewCommands(viewModel: viewModel)
        DiskCommands(viewModel: viewModel)
        CheatCommands(viewModel: viewModel)
      }
      if viewModel.showDebugMenu {
        DebugCommands(viewModel: viewModel)
      }

      CommandGroup(replacing: .help) {
        Button("Bubilator88 Help") {
          if let bookName = Bundle.main.object(forInfoDictionaryKey: "CFBundleHelpBookName") as? String {
            NSHelpManager.shared.openHelpAnchor("bubilator88-help", inBook: bookName)
          }
        }
        .keyboardShortcut("?", modifiers: .command)
      }
    }

    SwiftUI.Settings {
      SettingsView(viewModel: viewModel)
        .environment(Settings.shared)
    }

    // Regular `Window` (not `UtilityWindow`) so the debugger can become
    // the key window — UtilityWindow uses an NSPanel with the
    // `.nonactivatingPanel` style mask, which leaves the title bar
    // perpetually dimmed because the panel never takes key status.
    Window("Debugger", id: "debugger") {
      DebugView(viewModel: viewModel)
    }
    .defaultSize(width: 960, height: 680)
    .windowResizability(.contentMinSize)
    .windowToolbarStyle(.unifiedCompact)
    // The auto-generated "Debugger" menu entry in the standard
    // Window menu duplicates the one we already expose from the
    // Develop menu. Strip it.
    .commandsRemoved()

    // On-screen PC-8801 keyboard. Separate window so the emulation view
    // keeps driving frames; clicks feed the matrix via the ViewModel.
    Window("Software Keyboard", id: "software-keyboard") {
      SoftwareKeyboardView(viewModel: viewModel)
        .windowResizeBehavior(.disabled)
    }
    .windowResizability(.contentSize)
    .defaultPosition(.bottom)
    // The View menu already exposes "Software Keyboard"; drop the
    // auto-generated Window menu duplicate.
    .commandsRemoved()
  }
}
