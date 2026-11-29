import Foundation

// MARK: - Instant Replay

extension EmulatorViewModel {

  /// Hook up the recorder's failure report. Called once from `init`, before
  /// the emulation thread starts, since that thread reads the handler.
  func installInstantReplayFailureHandler() {
    instantReplayRecorder.onEncoderFailure = { [weak self] in
      Task { @MainActor in
        guard let self, Settings.shared.instantReplayEnabled else { return }
        // Turning the setting off disables Save Replay, so the feature no
        // longer looks on while recording nothing.
        Settings.shared.instantReplayEnabled = false
        self.showToast(String(localized: "Instant replay was turned off because recording failed",
                              comment: "Toast when the video encoder for instant replay fails to start or stops working"))
      }
    }
  }

  /// Push the instant replay settings to the recorder. Called whenever either
  /// setting changes (and once at launch).
  ///
  /// Turning it off also releases the encoder now, under the emulation queue
  /// that owns it, instead of on the next tick, which never comes while the
  /// machine is paused.
  func syncInstantReplaySettings() {
    let enabled = Settings.shared.instantReplayEnabled
    instantReplayRecorder.configure(
      enabled: enabled,
      durationSeconds: Settings.shared.instantReplayDurationSeconds
    )
    if !enabled {
      emuQueue.sync { instantReplayRecorder.beginTick(open: false) }
    }
  }

  /// Whether the Save Replay command is available.
  var canSaveReplay: Bool {
    Settings.shared.instantReplayEnabled && allows(.recording)
  }

  /// Save the buffered clip to the video recording folder.
  ///
  /// Never asks for a location and never reveals the file in Finder, even
  /// when manual recordings do: a replay is saved mid-game, and either
  /// would pull the player out of it. The toast names the file instead.
  func saveReplay() {
    guard canSaveReplay else { return }
    let directory = defaultVideoDirectory
    let fmt = DateFormatter.stable(pattern: "yyyy-MM-dd-HHmmss")
    let stem = "\(VideoRecorder.sanitize(videoRecordingBaseName))-replay-\(fmt.string(from: Date()))"
    do {
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    } catch {
      showToast(String(localized: "Replay could not be saved",
                       comment: "Instant replay save error toast"))
      return
    }

    instantReplayRecorder.save(in: directory, stem: stem) { [weak self] result in
      guard let self else { return }
      switch result {
      case .success(let url):
        self.showToast(String(format: String(localized: "Saved replay to %@",
                                             comment: "Instant replay saved toast"),
                              url.lastPathComponent))
      case .failure(InstantReplayRecorder.SaveError.empty):
        self.showToast(String(localized: "Nothing to save yet",
                              comment: "Instant replay save toast when the buffer is empty"))
      case .failure:
        self.showToast(String(localized: "Replay could not be saved",
                              comment: "Instant replay save error toast"))
      }
    }
  }
}
