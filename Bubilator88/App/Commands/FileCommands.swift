import SwiftUI

/// File Menu (added to the system File menu): memory images, save states and
/// captures. They go before the save group, which holds the system's Close, so
/// that Close comes last.
struct FileCommands: Commands {
  @Bindable var viewModel: EmulatorViewModel

  var body: some Commands {
    CommandGroup(replacing: .newItem) {
      Button {
        viewModel.showingMemoryImagePicker = true
      } label: {
        Label("Open Memory Image...", systemImage: "memorychip")
      }
      .disabled(!viewModel.allows(.state))
    }

    CommandGroup(before: .saveItem) {
      Group {
        Button {
          viewModel.quickSave()
        } label: {
          Label("Quick Save", systemImage: "square.and.arrow.down")
        }
        .keyboardShortcut("s", modifiers: .command)

        Button {
          viewModel.quickLoad()
        } label: {
          Label("Quick Load", systemImage: "square.and.arrow.up")
        }
        .keyboardShortcut("l", modifiers: .command)
        .disabled(!viewModel.hasQuickSave)

        if viewModel.hasQuickSave {
          Text(viewModel.quickSaveInfo)
            .font(.caption)
        }

        Divider()

        Button {
          viewModel.saveStateSheetMode = .save
          viewModel.showingSaveStateSheet = true
        } label: {
          Label("Save State...", systemImage: "tray.and.arrow.down")
        }
        .keyboardShortcut("s", modifiers: [.command, .shift])

        Button {
          viewModel.saveStateSheetMode = .load
          viewModel.showingSaveStateSheet = true
        } label: {
          Label("Load State...", systemImage: "tray.and.arrow.up")
        }
        .keyboardShortcut("l", modifiers: [.command, .shift])
      }
      .disabled(!viewModel.allows(.state))

      Divider()

      Button {
        viewModel.saveScreenshot()
      } label: {
        Label(
          Settings.shared.screenshotAutoSave
            ? "Save Screenshot"
            : "Save Screenshot…",
          systemImage: "camera"
        )
      }
      .disabled(!viewModel.allows(.capture))

      Button {
        viewModel.toggleRecording()
      } label: {
        if viewModel.vgmRecorder.isRecording {
          Label("Stop VGM Recording",
                systemImage: "stop.circle")
        } else if viewModel.isRecording {
          Label("Stop Audio Recording",
                systemImage: "stop.circle")
        } else if viewModel.recordsSoundChip {
          // VGM logs emulated time, so it needs no x1 and may run
          // alongside a video recording; say so by naming it.
          Label(
            Settings.shared.recordingAutoSave
              ? "Start VGM Recording"
              : "Start VGM Recording…",
            systemImage: "record.circle"
          )
        } else if viewModel.emulationSpeed != .x1 {
          // Audio is sampled at wall-clock; faster emulation speeds yield
          // pitch-shifted/desynced output. Force x1 first.
          Label("Start Audio Recording (set Emulation Speed to x1)",
                systemImage: "record.circle")
        } else {
          Label(
            Settings.shared.recordingAutoSave
              ? "Start Audio Recording"
              : "Start Audio Recording…",
            systemImage: "record.circle"
          )
        }
      }
      .keyboardShortcut("r", modifiers: [.command, .shift])
      .disabled(!viewModel.isRecording && !viewModel.recordsSoundChip
        && (viewModel.videoRecorder.isRecording || viewModel.emulationSpeed != .x1))
      .disabled(!viewModel.allows(.recording))

      Button {
        viewModel.toggleVideoRecording()
      } label: {
        if viewModel.videoRecorder.isRecording {
          Label("Stop Video Recording",
                systemImage: "stop.circle")
        } else if viewModel.emulationSpeed != .x1 {
          // Video timeline assumes wall-clock playback; faster emulation
          // speeds desync audio against video. Force x1 first.
          Label("Start Video Recording (set Emulation Speed to x1)",
                systemImage: "video.circle")
        } else {
          Label(
            Settings.shared.videoRecordingAutoSave
              ? "Start Video Recording"
              : "Start Video Recording…",
            systemImage: "video.circle"
          )
        }
      }
      .keyboardShortcut("v", modifiers: [.command, .shift])
      .disabled(viewModel.audioRecorder.isRecording
        || (!viewModel.videoRecorder.isRecording
          && viewModel.emulationSpeed != .x1))
      .disabled(!viewModel.allows(.recording))

      Button {
        viewModel.saveReplay()
      } label: {
        Label("Save Replay", systemImage: "film.stack")
      }
      .keyboardShortcut("s", modifiers: [.command, .option])
      .disabled(!viewModel.canSaveReplay)

      Divider()
    }
  }
}
