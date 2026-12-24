import SwiftUI

/// Emulator Menu
struct EmulatorCommands: Commands {
  @Bindable var viewModel: EmulatorViewModel

  var body: some Commands {
    CommandMenu("Emulator") {
      Group {
        Button {
          if viewModel.wantsToRun {
            viewModel.pause()
          } else {
            viewModel.resume()
          }
        } label: {
          Label(viewModel.wantsToRun ? "Pause" : "Resume",
                systemImage: viewModel.wantsToRun ? "pause.fill" : "play.fill")
        }
        .keyboardShortcut("p", modifiers: .command)

        Button {
          viewModel.reset()
        } label: {
          Label("Reset", systemImage: "arrow.counterclockwise")
        }
        .keyboardShortcut("r", modifiers: .command)
        // Holding Option turns Reset into Power Cycle (⌥⌘R).
        .modifierKeyAlternate(.option) {
          Button {
            viewModel.reset(cold: true)
          } label: {
            Label("Power Cycle", systemImage: "power")
          }
        }
      }
      .disabled(!viewModel.allows(.emulation))

      // ⌘Z is handled exclusively by AppDelegate's local NSEvent
      // monitor (hold mode) with EmulatorMetalView.performKeyEquivalent
      // as a backstop that consumes any event the monitor missed.
      // Deliberately *no* keyboardShortcut binding here: we don't
      // want AppKit dispatching menu actions on Cmd+Z autorepeats
      // (which throttled the hold step rate when the menu was
      // enabled) nor beeping (when it was disabled).
      // The menu entry is mouse-click-only and gives a one-shot
      // jump to the oldest snapshot via `viewModel.rewind()`.
      Button {
        viewModel.rewind()
      } label: {
        Label("Rewind (Hold ⌘Z)", systemImage: "gobackward")
      }
      .disabled(!viewModel.allows(.state))

      Divider()

      Picker("Emulation Speed", selection: $viewModel.emulationSpeed) {
        ForEach(EmulatorViewModel.EmulationSpeed.allCases, id: \.self) { speed in
          Text(speed.rawValue).tag(speed)
        }
      }
      .pickerStyle(.menu)
      .disabled(viewModel.videoRecorder.isRecording
        || viewModel.audioRecorder.isRecording)
      .disabled(!viewModel.allows(.emulation))

      Menu("Automation") {
        Toggle("Fast Forward While Loading", isOn: Bindable(Settings.shared).autoFastForward)
          .disabled(!viewModel.allows(.emulation))

        Toggle("Switch Mode and Clock Automatically", isOn: Bindable(Settings.shared).autoModeClock)
          .disabled(!viewModel.allows(.emulation))

        Toggle("Swap Disks Automatically", isOn: Bindable(Settings.shared).autoDiskSwap)
          .disabled(!viewModel.allows(.media))
      }

      Divider()

      Group {
        Picker("Boot Mode", selection: $viewModel.bootMode) {
          ForEach(EmulatorViewModel.BootMode.standardCases, id: \.self) { mode in
            Text(mode.rawValue).tag(mode)
          }
        }
        .pickerStyle(.inline)

        Divider()

        Picker("CPU Clock", selection: $viewModel.clock8MHz) {
          Text("8 MHz").tag(true)
          Text("4 MHz").tag(false)
        }
        .pickerStyle(.inline)
      }
      .disabled(!viewModel.allows(.emulation))

      Divider()

      Group {
        Button {
          viewModel.volumeUp()
        } label: {
          Label("Increase Volume", systemImage: "speaker.plus")
        }
        .keyboardShortcut(.upArrow, modifiers: .command)

        Button {
          viewModel.volumeDown()
        } label: {
          Label("Decrease Volume", systemImage: "speaker.minus")
        }
        .keyboardShortcut(.downArrow, modifiers: .command)
      }
      .disabled(!viewModel.allows(.audio))
    }
  }
}
