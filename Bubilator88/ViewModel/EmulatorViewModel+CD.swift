import SwiftUI
import Bubilator88Core

// MARK: - CD-ROM Operations

extension EmulatorViewModel {

  /// Open a CD image (`.cue` / `.ccd`, or the `.img` / `.bin` next to one)
  /// and boot it in N88-BASIC V2 at 8MHz, the mode the CD software is
  /// written for. The reset brings in the CD-ROM drive, which is there
  /// whenever a CD is in at reset, and the CD BIOS boots the disc. The mode
  /// and the clock stay that way afterwards. `cold` makes the reset a power
  /// cycle.
  @discardableResult
  func mountCD(url: URL, cold: Bool = false) -> Bool {
    guard checkAllowed(.media) else { return false }
    // Only the flag: the machine's copy is replaced at the reset below, not
    // under a running program.
    cdBiosAvailable = BIOSFiles.loadCDBios(from: BIOSFiles.directory) != nil
    guard cdBiosAvailable else {
      showAlert(
        title: String(localized: "CD Load Error", comment: "Alert title"),
        message: String(localized: "CDBIOS.ROM not found in \(BIOSFiles.directory.path)",
                        comment: "Alert message: the CD BIOS is missing")
      )
      return false
    }
    do {
      try insertCD(url: url)
    } catch {
      showAlert(
        title: String(localized: "CD Load Error", comment: "Alert title"),
        message: cdMountErrorMessage(error, url: url)
      )
      return false
    }
    // The storage rather than `bootMode` / `clock8MHz`, whose setters each
    // reset the machine; the reset below picks both up.
    _bootModeStorage = .n88v2
    Settings.shared.clock8MHz = true
    reset(cold: cold)
    return true
  }

  /// Put a CD in the drive and show it, without resetting: the drive and
  /// the CD BIOS come in at the next reset.
  func insertCD(url: URL) throws {
    try emu.sync { s in try s.pc88.mountCD(url: url) }
    Settings.shared.addRecentFile(url: url, kind: .cd)
    cdName = url.deletingPathExtension().lastPathComponent
    cdSourceURL = url
    isCDMounted = true
  }

  /// Entry point for a `.cue` / `.ccd` opened from Finder. A cold launch
  /// can deliver it before `ContentView.onAppear` has loaded the ROMs and
  /// started the loop, so it waits for `consumePendingCD()` then.
  func requestCDMount(url: URL) {
    guard checkAllowed(.media) else { return }
    launchStateRequest = nil
    if isMachineUp {
      mountCD(url: url)
    } else {
      pendingCDURL = url
    }
  }

  /// Called by `ContentView.onAppear` once the loop is running.
  func consumePendingCD() {
    guard let url = pendingCDURL else { return }
    pendingCDURL = nil
    mountCD(url: url)
  }

  /// Load CDBIOS.ROM into the machine, or drop it when the file has gone,
  /// ahead of a reset. Call with the emulation loop stopped; the hand-over
  /// still takes the emulation queue, which a debugger window or an AI tool may be
  /// using meanwhile.
  func refreshCDBios() {
    assertLoopStopped()
    let data = BIOSFiles.loadCDBios(from: BIOSFiles.directory)
    emu.sync { s in
      if let data {
        s.pc88.loadCDBios(data)
      } else {
        s.pc88.unloadCDBios()
      }
    }
    cdBiosAvailable = data != nil
  }

  /// Mount a previously-remembered CD via its bookmark.
  func mountRecentCD(_ entry: RecentDiskEntry) {
    guard let url = entry.resolveBookmark() else {
      Settings.shared.removeRecentFile(entry, kind: .cd)
      showAlert(
        title: String(localized: "CD Load Error", comment: "Alert title"),
        message: "Could not resolve \(entry.displayName)"
      )
      return
    }
    mountCD(url: url)
  }

  /// Take the CD out.
  func ejectCD() {
    emu.sync { s in s.pc88.ejectCD() }
    clearCDDisplay()
    // A snapshot from before the eject would put the drive back mid-read
    // with no disc to read from.
    clearRewindBuffer()
  }

  /// Show the drive as empty, after the disc came out in the machine.
  func clearCDDisplay() {
    cdName = "Empty"
    cdSourceURL = nil
    isCDMounted = false
  }

  /// After a save state is loaded: the state carries the drive's position
  /// but not the disc, so put back the one it was saved with, or none if it
  /// was saved empty. Called with the emulation loop stopped.
  ///
  /// The machine work takes the emulation queue, which a debugger window or an AI tool
  /// may be using meanwhile. `reattachCD` reads the image inside it; with the
  /// loop stopped, only they wait for that.
  func restoreCD(from meta: SaveMeta?) {
    assertLoopStopped()
    let url = meta?.cdSourceURL.map { URL(fileURLWithPath: $0) }
    // nil: nothing to put back. false: the image could not be attached.
    let attached: Bool? = emu.sync { s in
      guard s.pc88.isCDDriveActive, let url else {
        s.pc88.ejectCD()
        return nil
      }
      do {
        try s.pc88.reattachCD(url: url)
        return true
      } catch {
        s.pc88.ejectCD()
        return false
      }
    }
    guard attached == true, let url else {
      clearCDDisplay()
      if attached == false, let url {
        showToast(String(localized: "CD not found: \(url.lastPathComponent)",
                         comment: "Toast after loading a save state whose CD image is missing"))
      }
      return
    }
    cdName = meta?.cdName ?? url.deletingPathExtension().lastPathComponent
    cdSourceURL = url
    isCDMounted = true
  }

  func cdMountErrorMessage(_ error: Error, url: URL) -> String {
    switch error as? CDImageError {
    case .imageFileNotFound(let name):
      return String(localized: "\(name) not found next to \(url.lastPathComponent)",
                    comment: "Alert message: a file named by a CD sheet is missing")
    case .unsupportedTrackMode(let mode):
      return String(localized: "Tracks stored as \(mode) are not supported. Use an image with raw 2352-byte sectors.",
                    comment: "Alert message: a CD track in an unsupported format")
    case .noTracks:
      return String(localized: "\(url.lastPathComponent) lists no tracks",
                    comment: "Alert message: a CD sheet without tracks")
    case .unreadable, nil:
      return "Could not read \(url.lastPathComponent)"
    }
  }
}
