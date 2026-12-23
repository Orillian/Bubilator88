import Bubilator88Core
import Foundation

/// Answers a program that asks for another boot mode or clock, by switching
/// and resetting (`ScreenPrompt`).
extension EmulatorViewModel {

  /// The file in drive 1, by the same URL as in a save state. Swapping between
  /// the images of one file keeps what its program asked for.
  var promptDisk: String? {
    guard let name = drive0Name else { return nil }
    return drive0Info?.savedSourceURL?.path ?? name
  }

  /// Called from the 4Hz UI tick, so nothing happens while paused.
  func followPrompts() {
    guard Settings.shared.autoModeClock else {
      screenReader.stop(.prompts)
      promptTimer = PromptTimer()
      return
    }
    screenReader.start(.prompts, every: .seconds(2))
    promptTimer.update(screenReader.latest, at: .now)
    guard let prompt = promptTimer.due(at: .now), canAnswerPrompts, let reading = screenReader.latest else { return }
    // The screen may have moved on since the last OCR.
    guard ScreenPrompt.find(in: reading.updated(to: captureOCRFrame())) == prompt else { return }
    promptTimer.clear()
    answer(prompt)
  }

  /// A reset would ruin a recording, and a script brings its own setup.
  private var canAnswerPrompts: Bool {
    wantsToRun && allows(.emulation) && !isRecording && !videoRecorder.isRecording
      && !isPlayingScript && !isRecordingScript
  }

  func answer(_ prompt: ScreenPrompt) {
    // N-BASIC and custom DIP switches were set on purpose.
    guard let disk = promptDisk, [.n88v2, .n88v1h, .n88v1s].contains(bootMode) else { return }
    let old = MachineSetup(mode: bootMode, clock8MHz: activeClock8MHz)
    let new = old.answering(prompt)
    let earlier = promptedSetup.flatMap { $0.disk == disk ? $0.tried : nil } ?? []
    let tried = earlier.union([old])
    guard !tried.contains(new) else { return }
    promptedSetup = PromptedSetup(disk: disk, machine: new, tried: tried)
    performReset(resetTranslation: false)
    let changes = [
      new.mode == old.mode ? nil : new.mode.shortLabel,
      new.clock8MHz == old.clock8MHz ? nil : new.clock8MHz ? "8MHz" : "4MHz",
    ].compactMap { $0 }.joined(separator: " ")
    showToast(String(localized: "Switched to \(changes)"))
  }

  /// Puts the machine back to the user's own boot mode and clock, for a script
  /// about to set it up. What the script leaves out comes from the settings.
  func dropPromptedSetup() {
    guard promptedSetup != nil else { return }
    promptedSetup = nil
    let sw1 = bootMode.dipSw1, sw2 = bootMode.dipSw2, fast = clock8MHz
    emu.sync { s in
      s.pc88.dipSw1 = sw1
      s.pc88.dipSw2 = sw2
      s.pc88.clock8MHz = fast
    }
  }
}
