import AppKit
import UniformTypeIdentifiers
import Bubilator88Core

// MARK: - Timeline script playback (live mode)
//
// Step 4 of docs/SCRIPTING.md, app integration. Parses a script, configures the
// machine, then replays it live (in real time) on the app's own 60Hz loop.
// Playback is driven by `tickScriptPlayer(_:)`, called every frame from
// `beginHostFrame(_:)`.
//
// The app is not sandboxed (empty entitlements), so disks can be read directly
// from any path.

/// Identity of one drive's script mount, for change detection only.
nonisolated struct ScriptMountKey: Equatable {
  let path: String
  let imageIndex: Int
}

extension ScriptMountKey {
  nonisolated init(_ mount: ScriptPlayer.DriveMount) {
    self.init(path: mount.path, imageIndex: mount.imageIndex)
  }
}

extension ScriptPlayer {
  /// What the script has put in each drive, as values the main thread can
  /// take: the player itself stays on the emulation thread.
  nonisolated var driveMounts: [DriveMount?] { (0..<2).map { driveMount($0) } }
}

/// Script playback and operation recording, as the emulation thread holds
/// them.
///
/// Lives in `EmulationState`: the loop ticks the player and advances the
/// recorder every frame, so the main thread installs, removes and feeds them
/// through `emu.sync` only. `isPlayingScript` and `isRecordingScript` are the
/// main thread's copies for the UI.
nonisolated struct ScriptSession {
  /// The live script being replayed, ticked before each machine frame.
  var player: ScriptPlayer?

  /// The player `playScript` has built and set up but not installed yet. It
  /// holds the machine, so it waits here rather than on the main thread
  /// until `player` takes it.
  var staged: ScriptPlayer?

  /// The operation recording in progress. Fed real key and disk events; its
  /// `frameIndex` advances after each machine frame.
  var recorder: ScriptRecorder?

  /// Directory of the script being replayed, which its relative disk paths
  /// resolve against. Kept after playback, so each drive's `MountedDiskInfo`
  /// can be rebuilt then.
  var dir: URL?

  /// What each drive's `MountedDiskInfo` was last rebuilt from during
  /// playback: the mounted path and image index, or nil for an empty drive.
  private(set) var mounts: [ScriptMountKey?] = [nil, nil]

  /// Records `key` as the drive's script mount, and returns whether it
  /// differs from the last one, so a mid-script `disk swap`, `disk select`
  /// or `disk eject` reaches the status bar and the Disk menu right away.
  mutating func noteMount(_ key: ScriptMountKey?, drive: Int) -> Bool {
    guard key != mounts[drive] else { return false }
    mounts[drive] = key
    return true
  }

  /// Hands a key event to the recording, if one is running. Only the user's
  /// own keys (`record: true`) are recorded: the script player and the paste
  /// queue inject keys that a recording must not capture.
  func record(_ event: InputEvent) {
    guard let recorder else { return }
    switch event {
    case .pressKey(let key, record: true): recorder.keyDown(key)
    case .releaseKey(let key, record: true): recorder.keyUp(key)
    default: break
    }
  }
}

extension EmulatorViewModel {

  /// From the Develop menu: choose a timeline script and replay it live.
  func openAndPlayScript() {
    let panel = NSOpenPanel()
    panel.allowsMultipleSelection = false
    panel.canChooseDirectories = false
    // Prefer the custom UTI (.b88script), but still allow plain text for
    // compatibility.
    let scriptType = UTType("com.bubio.bubilator88.timeline-script")
    panel.allowedContentTypes = [scriptType, .plainText, .text].compactMap { $0 }
    panel.message = String(localized: "Choose a timeline script to play",
                           comment: "Prompt in the open panel for picking a .b88script file")
    panel.directoryURL = OpenPanelFolders.shared.folder(for: .script)
    guard panel.runModal() == .OK, let url = panel.url else { return }
    OpenPanelFolders.shared.remember(file: url, for: .script)
    playScript(url: url)
  }

  /// Entry point from AppDelegate, for double-clicking a `.b88script` or using
  /// "Open With".
  ///
  /// Playback has to wait until the draw loop is up. Otherwise `playScript`'s
  /// `start()` sets the machine running while `metalView` is still nil, the
  /// later `start()` in `ContentView.onAppear` becomes a no-op, and the draw
  /// loop never starts — the disk mounts but nothing boots. So: replay
  /// immediately once the machine is up (`isMachineUp`), otherwise defer to
  /// onAppear.
  func requestScriptPlayback(url: URL) {
    guard checkAllowed(.script) else { return }
    launchStateRequest = nil
    if isMachineUp {
      playScript(url: url)
    } else {
      pendingScriptURL = url
    }
  }

  /// Called by `ContentView.onAppear` right after `start()`, to replay a script
  /// that a cold-launch open left pending, now that the UI is fully ready.
  func consumePendingScript() {
    guard let url = pendingScriptURL else { return }
    pendingScriptURL = nil
    playScript(url: url)
  }

  /// Parses a script, configures the machine with a cold reset, and begins live
  /// playback.
  func playScript(url: URL) {
    // A Finder double-click can arrive before onAppear's loadROMs. Replaying
    // without ROMs loaded would never boot, so guard against it here.
    if !romLoaded { loadROMs() }

    let text: String
    do {
      text = try String(contentsOf: url, encoding: .utf8)
    } catch {
      showAlert(title: String(localized: "Cannot Open Script",
                              comment: "Alert title: a .b88script file could not be read"),
                message: ScriptErrorLocalization.message(for: error))
      return
    }

    let steps: [ScriptStep]
    do {
      steps = try ScriptParser.parse(text)
    } catch let e as ScriptError {
      showAlert(title: String(localized: "Script Parse Error",
                              comment: "Alert title: a .b88script file is malformed"),
                message: String(format: String(
                  localized:                   "%1$@ line %2$ld: %3$@",
                  comment: "Script parse error detail. %1 file name, %2 line number, %3 parser message"),
                url.lastPathComponent, e.line, ScriptErrorLocalization.message(for: e)))
      return
    } catch {
      showAlert(title: String(localized: "Script Parse Error",
                              comment: "Alert title: a .b88script file is malformed"),
                message: error.localizedDescription)
      return
    }

    // Disk paths resolve against the script's own directory; absolute paths are
    // used as-is. The loader captures the local `scriptDir` rather than
    // reading the session's, which outlives this script.
    let scriptDir = url.deletingLastPathComponent()
    let loader: ScriptPlayer.FileLoader = { [weak self] path in
      let fileURL = self?.resolveScriptDiskURL(path, scriptDir: scriptDir)
        ?? URL(filePath: path)
      return [UInt8](try Data(contentsOf: fileURL))
    }

    // Stop the draw loop — which is what gives exclusive access to the machine —
    // then cold reset and apply the setup. The session's directory is set
    // after cancelScriptPlayback(); otherwise cancel, which rebuilds the
    // previous script's player, would resolve its relative paths against the
    // new directory.
    cancelScriptPlayback()
    stop()
    turboMode = false
    cancelPasteQueue()
    dropPromptedSetup()

    var setupError: Error?
    let mounts = emu.sync { s -> [ScriptPlayer.DriveMount?] in
      let player = ScriptPlayer(pc88: s.pc88, loader: loader)
      s.script.dir = scriptDir
      // Scripts do not record the CD drive; leaving it out keeps playback
      // booting the way the recording did. The disc comes out with it, so
      // the status bar and later save states agree with the machine.
      s.pc88.cdDriveInstalled = false
      s.pc88.ejectCD()
      s.pc88.reset(preserveRAM: false)
      do {
        try player.beginLive(steps)
        s.script.staged = player
      } catch {
        setupError = error
        player.cancelLive()
      }
      return player.driveMounts
    }

    clearCDDisplay()

    if let setupError {
      // The machine is reset and has whatever the setup got to mount.
      rebuildDriveInfoFromScript(mounts: mounts)
      identifyGame()
      renderScreen()
      showAlert(title: String(localized: "Script Playback Error",
                              comment: "Alert title: playing a .b88script failed"),
                message: ScriptErrorLocalization.message(for: setupError))
      return
    }

    isPlayingScript = true
    // Adopt the script's boot/clock header as the app's current settings, so the
    // status bar and menus match how the machine is actually configured.
    adoptScriptSetup(steps)
    // Reflect the disks the setup mounted with the same information a manual
    // mount produces, so image selection stays available from the Disk menu
    // during playback.
    rebuildDriveInfoFromScript(mounts: mounts)
    identifyGame()
    // Installed last, like `cancelScriptPlayback()` takes it out. From here on
    // the emulation thread ticks the player and notes its mounts, and an AI
    // agent's `run_frames` does so even before `start()`, so everything above
    // has to be done by then.
    emu.sync { s in
      s.script.player = s.script.staged
      s.script.staged = nil
    }
    showToast(String(localized: "Script playback started",
                     comment: "Toast shown when .b88script playback begins"))
    start()
  }

  /// Call every frame, **immediately before** the machine frame, from
  /// `beginHostFrame(_:)`. Runs on the emulation thread and touches `machine`
  /// directly, like `tickPasteQueue` — the caller already holds the emulation queue, so
  /// nothing here may take it again.
  nonisolated func tickScriptPlayer(_ s: EmulationState) {
    guard let player = s.script.player else { return }
    let ongoing: Bool
    do {
      ongoing = try player.liveTick()
    } catch {
      s.script.player = nil
      syncScriptMountsIfChanged(s, player: player)
      DispatchQueue.main.async { [weak self] in
        self?.isPlayingScript = false
        self?.showAlert(title: String(localized: "Script Playback Error",
                                      comment: "Alert title: playing a .b88script failed"),
                        message: ScriptErrorLocalization.message(for: error))
      }
      return
    }
    // A `disk swap` / `disk select` / `disk eject` executed by this tick has to
    // reach the UI now, not when playback ends — hence before the `ongoing`
    // guard below.
    syncScriptMountsIfChanged(s, player: player)
    guard !ongoing else { return }
    // Playback finished. Reflect state on main, from the mounts as they are
    // now: the player stays on this thread.
    s.script.player = nil
    let mounts = player.driveMounts
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      self.isPlayingScript = false
      self.rebuildDriveInfoFromScript(mounts: mounts)
      self.showToast(String(localized: "Script playback finished",
                            comment: "Toast shown when .b88script playback ends"))
    }
  }

  /// Cancels a script in progress, for the Develop menu's stop and for resets.
  func cancelScriptPlayback() {
    // The emulation loop ticks the player every frame, so it comes out under
    // the queue together with the cancellation — otherwise the loop could
    // tick a player that has already been torn down.
    // The mounts are read there too, and only they come back: the player never
    // leaves the emulation thread once installed.
    let mounts = emu.sync { s -> [ScriptPlayer.DriveMount?]? in
      guard let player = s.script.player else { return nil }
      s.script.player = nil
      player.cancelLive()
      return player.driveMounts
    }
    guard let mounts else { return }
    isPlayingScript = false
    // Rebuild driveXInfo from the mount details so that disks left in the drives
    // at cancellation stay selectable, just as after a manual mount.
    rebuildDriveInfoFromScript(mounts: mounts)
  }

  /// Adopts a script's setup (`boot` / `clock` / `dipsw1/2`) as the app's current
  /// settings.
  ///
  /// `beginLive` has already configured the machine, so this only syncs the
  /// ViewModel's display and settings state. It deliberately does not call
  /// `applyBootMode`, which would reset again and destroy what the script set up.
  /// Same approach as `performLoad` for save states: leave the machine alone and
  /// let the ViewModel state follow it.
  ///
  /// Boot mode and DIPSW are derived backwards from **the machine's real state
  /// after `beginLive`** (`machine.bus`). `Pc88Bus.reset` preserves the DIPSW, so
  /// the status bar, `Settings` and the machine always agree whether the script
  /// used a `boot` line, raw `dipsw` values, or no header at all — in which case
  /// this is a no-op. Same preset/custom branch as `performLoad`.
  ///
  /// **Call only with the loop stopped.** The single call site is `playScript`,
  /// between its `stop()` and its `start()`, so the machine shows the setup and
  /// nothing past it. The reads still take the emulation queue, which a debugger window
  /// or an AI tool may be using meanwhile (`THREADING.md` §2).
  func adoptScriptSetup(_ steps: [ScriptStep]) {
    // Persist the clock/monitor/memwait only when the script stated them, so an
    // omitted header never rewrites the user's setting. The display always
    // tracks the machine's actual value.
    setupScan: for step in steps {
      switch step {
      case .clock(let mhz):
        Settings.shared.clock8MHz = (mhz == 8)
      case .monitor(let type):
        Settings.shared.monitorType = type
      case .memoryWait(let v):
        Settings.shared.memoryWaitDip = v
      case .boot, .dipsw1, .dipsw2, .diskMount:
        continue  // still in the setup block — keep scanning
      default:
        break setupScan  // the timeline has started
      }
    }
    syncActiveClockFromMachine()

    // Boot mode: map the machine's DIPSW back onto a preset. On a match adopt
    // that mode's canonical DIPSW; otherwise take the raw values as Custom.
    // Same shape as performLoad.
    let (sw1, sw2) = whileStopped { s in (s.pc88.dipSw1, s.pc88.dipSw2) }
    let preset = BootModePreset.from(dipSw1: sw1, dipSw2Base: sw2)
    if preset == .custom {
      _bootModeStorage = .custom
      Settings.shared.dipSw1 = sw1
      Settings.shared.dipSw2Base = sw2
    } else {
      let mode = BootMode(rawValue: preset.rawValue) ?? .custom
      _bootModeStorage = mode
      Settings.shared.dipSw1 = mode.dipSw1
      Settings.shared.dipSw2Base = mode.dipSw2
    }
  }

  /// Resolves a disk path from a script to a URL: absolute paths as-is, relative
  /// ones against the script's own directory. Same rule as `playScript`'s loader.
  nonisolated func resolveScriptDiskURL(_ path: String, scriptDir: URL) -> URL {
    (path as NSString).isAbsolutePath
      ? URL(filePath: path)
      : scriptDir.appending(component: path)
  }

  /// Builds the `DriveState` a script mount corresponds to — the same shape a
  /// manual mount (`mountDiskImage`) produces, so image selection from the Disk
  /// menu keeps working. Pure ViewModel state: it touches neither `machine` nor
  /// the emulation queue. The latter is what makes it callable from the emulation
  /// thread — that path holds the emulation queue, so taking it here would deadlock.
  nonisolated func makeScriptDriveState(_ mount: ScriptPlayer.DriveMount, scriptDir: URL) -> DriveState {
    let url = resolveScriptDiskURL(mount.path, scriptDir: scriptDir)
    let fileName = url.deletingPathExtension().lastPathComponent
    let info = makeDirectDiskInfo(allImages: mount.images, fileName: fileName,
                                  imageIndex: mount.imageIndex, sourceURL: url)
    let index = info.currentImageIndex
    return DriveState(name: info.imageNames[index], fileName: fileName, info: info,
                      writeProtected: mount.images[index].writeProtected)
  }

  /// Reflects a mid-playback `disk swap` / `disk select` / `disk eject` in the UI.
  ///
  /// Called every frame from `tickScriptPlayer` on the emulation thread: the drive
  /// mounts are read and the `DriveState` built here (both are pure, and the
  /// player is only touched from this thread), while the `@Observable`
  /// assignment is dispatched to main. Drives the script never touched are left
  /// alone — unlike `rebuildDriveInfoFromScript` this never consults
  /// `machine.subSystem.drives`, which would race `machine.runFrame()`.
  nonisolated func syncScriptMountsIfChanged(_ s: EmulationState, player: ScriptPlayer) {
    var updates: [(drive: Int, state: DriveState)] = []
    for drive in 0..<2 {
      let mount = player.driveMount(drive)
      guard s.script.noteMount(mount.map(ScriptMountKey.init), drive: drive) else { continue }
      if let mount, let scriptDir = s.script.dir {
        updates.append((drive, makeScriptDriveState(mount, scriptDir: scriptDir)))
      } else {
        updates.append((drive, .empty))
      }
    }
    guard !updates.isEmpty else { return }
    let handoff = updates
    DispatchQueue.main.async { [weak self] in
      guard let self else { return }
      for update in handoff { self.applyDriveState(update.state, drive: update.drive) }
    }
  }

  /// Rebuilds `MountedDiskInfo` for each drive from the script's mounts
  /// (`ScriptPlayer.driveMounts`), when playback starts, finishes or is
  /// cancelled.
  ///
  /// A script drives `machine` directly, which leaves `driveXInfo` empty and —
  /// unlike a manual mount — makes image selection unavailable from the Disk
  /// menu. Assembling the same information the manual path (`mountDiskImage`)
  /// produces keeps multi-image D88 selection working afterwards.
  /// Two of the three call sites run with the emulation loop still going — the
  /// status bar's stop button and Develop ▸ Stop Script Playback, both through
  /// `cancelScriptPlayback()`, and the playback-finished hop in
  /// `tickScriptPlayer` — so the machine's own drive state is sampled once
  /// under the queue rather than read straight off `machine`:
  /// `SubSystem.commitPendingMounts()` writes `drives[i]` from the emulation
  /// thread at the top of every sub-CPU run, which is exactly the swap-delay
  /// case noted below (`THREADING.md` §2). Only ever
  /// reached from main — `tickScriptPlayer` hops through
  /// `DispatchQueue.main.async` first — so taking the queue cannot deadlock
  /// against `runFrameForMetal`.
  func rebuildDriveInfoFromScript(mounts: [ScriptPlayer.DriveMount?]) {
    // Prefer what the script mounted in each drive. During the swap delay of
    // a disk swap or select, machine.subSystem.drives[drive] is briefly nil,
    // but pendingMount is always committed eventually — so rebuild from
    // the script's mounts rather than from the machine's instantaneous state.
    // The session notes the same mounts, so the next tick of a playing script
    // reports only what changes after this.
    let (scriptDir, machineDriveNames) = emu.sync { s -> (URL?, [String?]) in
      for drive in 0..<2 {
        let used = s.script.dir == nil ? nil : mounts[drive]
        _ = s.script.noteMount(used.map(ScriptMountKey.init), drive: drive)
      }
      return (s.script.dir, (0..<2).map { s.pc88.mountedDisk(drive: $0)?.name })
    }
    for drive in 0..<2 {
      if let mount = mounts[drive], let scriptDir {
        applyDriveState(makeScriptDriveState(mount, scriptDir: scriptDir), drive: drive)
        continue
      }
      // Drives the script never touched follow the machine's actual state, as
      // sampled above — one read, so the presence check and the name can no
      // longer disagree across a commit.
      if let name = machineDriveNames[drive] {
        // An existing disk, e.g. a manual mount: update the name only and keep
        // driveXInfo.
        if drive == 0 { drive0Name = name } else { drive1Name = name }
      } else {
        applyDriveState(.empty, drive: drive)
      }
    }
  }
}
