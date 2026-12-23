import Bubilator88Core
import Foundation

/// Answers a program that asks for another boot mode or clock, by switching
/// and resetting (`ScreenPrompt`), or for another disk (`DiskPrompt`).
extension EmulatorViewModel {

  /// The file in drive 1, by the same URL as in a save state. Swapping between
  /// the images of one file keeps what its program asked for.
  var promptDisk: String? {
    guard let name = drive0Name else { return nil }
    return drive0Info?.savedSourceURL?.path ?? name
  }

  /// Called from the 4Hz UI tick, so nothing happens while paused.
  func followPrompts() {
    let settings = Settings.shared
    if settings.autoModeClock || settings.autoDiskSwap {
      screenReader.start(.prompts, every: .seconds(2))
    } else {
      screenReader.stop(.prompts)
    }
    // A script brings its own setup and disks.
    let canAnswer = wantsToRun && !isPlayingScript && !isRecordingScript
    if settings.autoModeClock {
      // A reset would ruin a recording.
      let canReset = canAnswer && allows(.emulation) && !isRecording && !videoRecorder.isRecording
      if let prompt = due(&setupTimer, if: canReset, find: ScreenPrompt.find) { answer(prompt) }
    } else {
      setupTimer = PromptTimer()
    }
    if settings.autoDiskSwap {
      let canSwap = canAnswer && allows(.media) && !drive0Access && !drive1Access
      let images = (drive0Info ?? drive1Info)?.promptNames ?? []
      if let wanted = due(&diskTimer, if: canSwap, find: { DiskPrompt.find(in: $0, images: images) }) {
        swapDisks(to: wanted)
      }
    } else {
      diskTimer = PromptTimer()
    }
  }

  /// The message to answer now, once for each time it appears.
  private func due<Prompt>(_ timer: inout PromptTimer<Prompt>, if canAnswer: Bool,
                           find: (ScreenReading) -> Prompt?) -> Prompt? {
    timer.update(screenReader.latest, at: .now, find: find)
    guard let prompt = timer.due(at: .now), canAnswer, let reading = screenReader.latest,
          // The screen may have moved on since the last OCR.
          find(reading.updated(to: captureOCRFrame())) == prompt else { return nil }
    timer.markAnswered()
    return prompt
  }

  /// Puts images of the mounted file into the drives, all of them or none.
  func swapDisks(to wanted: [Int: Int]) {
    let old = [drive0Info, drive1Info]
    guard let file = old[0] ?? old[1] else { return }
    let new = [0, 1].map { drive in wanted[drive].map { file.withImageIndex($0) } ?? old[drive] }
    let changed = [0, 1].filter { new[$0]?.writeBackTarget != old[$0]?.writeBackTarget }
    // One image in both drives would be written back twice.
    guard new[0]?.writeBackTarget != new[1]?.writeBackTarget,
          changed.allSatisfy({ canReplaceDisk(in: $0, from: file) }) else { return }
    // Both drives first: a disk can move from one to the other.
    diskWriteBackScheduler.flushAll()
    guard !diskWriteBackFailed.contains(true),
          changed.allSatisfy({ (new[$0]?.writeBackTarget).flatMap(loadImage) != nil }) else { return }
    var names: [String] = []
    for drive in changed {
      guard let info = new[drive],
            switchDiskImage(drive: drive, index: info.currentImageIndex, from: info) else { continue }
      names.append(info.imageNames[info.currentImageIndex])
    }
    if !names.isEmpty { showToast(String(localized: "Switched to \(names.joined(separator: ", "))")) }
  }

  /// Not a disk of another file, nor one that the user has write-protected: the
  /// next disk would come without the protection.
  private func canReplaceDisk(in drive: Int, from file: MountedDiskInfo) -> Bool {
    guard let info = drive == 0 ? drive0Info : drive1Info else { return true }
    let isProtected = drive == 0 ? drive0WriteProtected : drive1WriteProtected
    return info.savedSourceURL == file.savedSourceURL && info.imageNames == file.imageNames
      && (!isProtected || loadImage(info.writeBackTarget)?.writeProtected == true)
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

extension MountedDiskInfo {
  /// `imageNames` for `DiskPrompt`. The app calls unnamed images by their file,
  /// some with a number from 0 as in `Game #0`; programs count from 1.
  var promptNames: [String] {
    imageNames.enumerated().map { index, name in
      guard let file = imageGroups.last(where: { $0.startIndex <= index }), file.count > 1 else { return name }
      let position = index - file.startIndex
      return [file.d88FileName, "\(file.d88FileName) #\(position)"].contains(name) ? "Disk \(position + 1)" : name
    }
  }
}
