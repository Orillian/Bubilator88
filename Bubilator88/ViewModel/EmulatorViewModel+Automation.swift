import AppKit
import Foundation
@_spi(Debug) import Bubilator88Automation
@_spi(Debug) import Bubilator88Core

// MARK: - AI agent control (MCP)

extension EmulatorViewModel {

  /// Start or stop the AI tools server to match Settings.
  ///
  /// Each server is a new session: the previous agent's hold on the debugger
  /// goes with it, and the new listener waits for the old one to let go of
  /// the port.
  func applyAutomationSetting() {
    let previous = automationServer
    automationServer = nil
    if automationNeedsDebugger {
      automationNeedsDebugger = false
      updateDebuggerAttachment()
    }
    // The watches, write tracking and profiling were the agent's alone and
    // the debugger window cannot show them, so they end with its session.
    // Breakpoints stay: the window shares them.
    debugger.removeAllWatches()
    debugger.isTrackingWrites = false
    emu.async { $0.pc88.profiler = nil }
    let settings = Settings.shared
    guard settings.automationEnabled,
          Settings.automationPortRange.contains(settings.automationPort),
          let port = UInt16(exactly: settings.automationPort) else {
      previous?.stop()
      return
    }
    let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0.0"
    let handler = MCPHandler(tools: AutomationTools(host: AppAutomationHost(viewModel: self)),
                             serverVersion: version)
    let server = AutomationHTTPServer(port: port, token: settings.automationToken) { handler.handle($0) }
    server.onFailure = { [weak self] message in
      self?.showAlert(title: String(localized: "AI Control Unavailable", comment: ""), message: message)
    }
    automationServer = server
    if let previous {
      previous.stop { server.start() }
    } else {
      server.start()
    }
  }

  /// Whether AI tools may connect. The Settings toggle and the Develop menu
  /// both set it here, so the server follows whichever is used.
  var automationEnabled: Bool {
    get { Settings.shared.automationEnabled }
    set {
      Settings.shared.automationEnabled = newValue
      applyAutomationSetting()
    }
  }

  var automationPort: Int {
    get { Settings.shared.automationPort }
    set {
      Settings.shared.automationPort = newValue
      applyAutomationSetting()
    }
  }

  /// The AI tools server's Streamable HTTP endpoint.
  var automationServerURL: String {
    "http://127.0.0.1:\(Settings.shared.automationPort)/mcp"
  }

  func copyAutomationRegistration(_ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
    showToast(String(localized: "Copied", comment: ""))
  }
}

/// The app's side of the AI tools: the machine the user sees, driven so that
/// the window, the debugger window and Settings follow along.
///
/// Called on the server's queue. Machine access goes through `emu`;
/// anything that touches the view model hops to the main thread first.
nonisolated final class AppAutomationHost: AutomationHost, @unchecked Sendable {
  private weak var viewModel: EmulatorViewModel?
  private let emu: EmulationQueue
  let debugger: Debugger

  @MainActor init(viewModel: EmulatorViewModel) {
    self.viewModel = viewModel
    emu = viewModel.emu
    debugger = viewModel.debugger
  }

  /// Run `body` on the main thread with the view model.
  private func onMain<T: Sendable>(_ body: @MainActor (EmulatorViewModel) throws -> T) throws -> T {
    try DispatchQueue.main.sync {
      try MainActor.assumeIsolated {
        guard let viewModel else { throw AutomationError("The emulator window is gone.") }
        return try body(viewModel)
      }
    }
  }

  func withMachine<T>(_ body: (PC88) throws -> T) throws -> T {
    // The core's protocol leaves `T` unbounded, so this cannot be `emu.sync`.
    try emu.withMachineForAutomation(body)
  }

  func runFrames(_ count: Int, beforeEach: (PC88) -> Bool) throws -> Int {
    try runFrames(count, beforeEach: beforeEach, afterEach: { _ in })
  }

  func runFrames(_ count: Int, beforeEach: (PC88) -> Bool, afterEach: (PC88) -> Void) throws -> Int {
    // The AI takes the machine over: real-time running stops and stays
    // stopped, so the next look at the screen shows what these frames did.
    let viewModel = try onMain { viewModel in
      if viewModel.wantsToRun { viewModel.pause() }
      return viewModel
    }
    // One frame per turn on the queue, so the user's menu actions, which
    // wait for it, are not held up for the whole run.
    var frames = 0
    while frames < count {
      let ran = viewModel.emu.sync { s -> Bool in
        // The user resumed real time: leave the machine to it.
        guard !viewModel.emulationLoop.shouldRun, beforeEach(s.pc88) else { return false }
        viewModel.applyPendingInput(s)
        viewModel.runHostFrame(s)
        afterEach(s.pc88)
        // Nothing plays while paused; drop the sound rather than let it
        // burst out when real time resumes.
        _ = s.pc88.takeAudioSamples()
        return true
      }
      guard ran else { break }
      frames += 1
      if debugger.isPaused { break }
    }
    try onMain { $0.renderSingleFrame() }
    return frames
  }

  func setDebuggerAttached(_ attached: Bool) throws {
    try onMain { viewModel in
      viewModel.automationNeedsDebugger = attached
      viewModel.updateDebuggerAttachment()
    }
  }

  var isRunningInRealTime: Bool {
    (try? onMain { $0.wantsToRun }) ?? false
  }

  func setRunningInRealTime(_ running: Bool) throws {
    try onMain { viewModel in
      if running { viewModel.resume() } else { viewModel.pause() }
    }
  }

  func reset(cold: Bool, mode: BootMode?, clock8MHz: Bool?) throws {
    try reset(cold: cold, mode: mode, clock8MHz: clock8MHz, extRAMCards: nil)
  }

  /// The DIP switches are applied as at the user's Reset; `cold` makes it a
  /// Power Cycle. A clock given here lasts until the user's next reset,
  /// leaving their setting alone. The extended RAM changes the setting, as a
  /// launch argument or a loaded state does: left alone, the user's next
  /// Reset would refit the old size and lose what is in it.
  func reset(cold: Bool, mode: BootMode?, clock8MHz: Bool?, extRAMCards: Int?) throws {
    try reset(cold: cold, mode: mode, clock8MHz: clock8MHz, extRAMCards: extRAMCards, pcgEnabled: nil)
  }

  /// The PCG-8800, like the extended RAM, changes the setting, which
  /// `performReset` applies.
  func reset(cold: Bool, mode: BootMode?, clock8MHz: Bool?, extRAMCards: Int?, pcgEnabled: Bool?) throws {
    if extRAMCards != nil, !cold {
      throw AutomationError("The extended RAM changes at a cold reset only.")
    }
    if pcgEnabled != nil, !cold {
      throw AutomationError("The PCG-8800 changes at a cold reset only.")
    }
    try onMain { viewModel in
      // `performReset` → `loadROMs()` fits the new size.
      if let extRAMCards { Settings.shared.extramCards = extRAMCards }
      if let pcgEnabled { Settings.shared.pcgEnabled = pcgEnabled }
      if let mode {
        viewModel._bootModeStorage = switch mode {
        case .n88v2: .n88v2
        case .n88v1h: .n88v1h
        case .n88v1s: .n88v1s
        case .nbasic: .n
        }
      }
      viewModel.performReset(resetTranslation: true, clock8MHz: clock8MHz, cold: cold)
    }
  }

  func mountDisk(drive: Int, url: URL, imageIndex: Int, writeProtected: Bool) throws -> String {
    let data: Data
    do {
      data = try Data(contentsOf: url)
    } catch {
      throw AutomationError("Cannot read \(url.path): \(error.localizedDescription)")
    }
    var disks = D88Disk.parseAll(data: Array(data))
    guard !disks.isEmpty else {
      throw AutomationError("\(url.lastPathComponent) is not a D88 disk image.")
    }
    guard disks.indices.contains(imageIndex) else {
      throw AutomationError("\(url.lastPathComponent) holds \(disks.count) image(s); image \(imageIndex) does not exist.")
    }
    disks[imageIndex].writeProtected = disks[imageIndex].writeProtected || writeProtected
    let name = disks[imageIndex].name
    try onMain { viewModel in
      viewModel.mountDiskExplicit(disks: disks, imageIndex: imageIndex, url: url, drive: drive)
    }
    return name
  }

  func ejectDisk(drive: Int) throws {
    try onMain { $0.ejectDisk(drive: drive) }
  }

  func saveState(to url: URL) throws {
    try onMain { viewModel in
      let wasRunning = viewModel.isLoopActive
      if wasRunning { viewModel.stop() }
      defer { if wasRunning { viewModel.start() } }
      try viewModel.writeSaveState(to: url)
      viewModel.saveStateRevision += 1
    }
  }

  func loadState(from url: URL) throws {
    try onMain { viewModel in
      guard !viewModel.control.isQuitSheetUp else {
        throw AutomationError("The quit sheet is open.")
      }
      try viewModel.applySaveState(Data(contentsOf: url), from: url)
    }
  }

  func mountTape(url: URL) throws -> TapeFormat {
    guard FileManager.default.isReadableFile(atPath: url.path) else {
      throw AutomationError("Cannot read \(url.path).")
    }
    return try onMain { viewModel in
      // The tool boots the tape itself when asked (tape boot), keeping the
      // machine paused; Auto Boot would set it running.
      guard viewModel.insertTape(url: url), let format = viewModel.tapeFormat else {
        throw AutomationError("Cannot load \(url.lastPathComponent) as a tape.")
      }
      return format
    }
  }

  func rewindTape() throws {
    try onMain { $0.rewindTape() }
  }

  func ejectTape() throws {
    try onMain { $0.ejectTape() }
  }

  func mountCD(url: URL) throws {
    try onMain { viewModel in
      do {
        try viewModel.insertCD(url: url)
      } catch {
        throw AutomationError(viewModel.cdMountErrorMessage(error, url: url))
      }
    }
  }

  func ejectCD() throws {
    try onMain { $0.ejectCD() }
  }

  func setWriteProtect(drive: Int, protected: Bool) throws {
    try onMain { $0.setWriteProtect(drive: drive, protected: protected) }
  }

  var cdName: String? {
    try? onMain { $0.isCDMounted ? $0.cdName : nil }
  }

  var tapeName: String? {
    try? onMain { $0.isTapeMounted ? $0.tapeName : nil }
  }
}
