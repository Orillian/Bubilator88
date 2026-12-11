import Bubilator88Core
import Synchronization

/// What the host types into the machine on the user's behalf: pasted text and
/// romaji, and the two sequencers that type through it (Tape > Auto Boot and
/// `.n80` memory-image loads).
///
/// The main thread starts and cancels these, and the emulation loop ticks them
/// once per frame. The view model keeps this in a `Mutex`, so every method runs
/// under the lock. The parts are private: what is inside is reached only
/// through the methods, and so only under the lock. `withLock` alone would not
/// enforce that: although the core's classes are not `Sendable`,
/// `withLock { $0.paste }` compiles.
///
/// One lock covers all three because the sequencers check the paste queue and
/// type into it within a single tick, and a cancel stops them together. It is
/// not `EmulationQueue`: typing a key must not wait up to a frame for the
/// running machine.
nonisolated struct HostTyping {
  /// Replays text as simulated keystrokes.
  private let paste = TextPasteQueue()

  /// Types `LOAD "CAS:"` and `RUN` for Tape > Auto Boot.
  private let tapeAutoBoot = TapeAutoBoot()

  /// Restores a `.n80` memory image once N-BASIC is up, and types `RUN` if it
  /// needs it.
  private let memoryImageBoot = MemoryImageBoot()

  // MARK: Paste

  /// Queues `text` to be typed.
  func enqueue(_ text: String) {
    paste.enqueue(text)
  }

  /// True when the paste queue has nothing left to type.
  var isPasteEmpty: Bool { paste.isEmpty }

  /// True while anything is typing or waiting to type.
  var isBusy: Bool {
    !paste.isEmpty || tapeAutoBoot.isActive || memoryImageBoot.isActive
  }

  /// Advances the paste queue one frame and returns the key events it makes.
  /// Emulation thread.
  func tickPaste() -> [TextPasteQueue.KeyEvent] {
    var events: [TextPasteQueue.KeyEvent] = []
    paste.tick { events.append($0) }
    return events
  }

  /// Stops everything and returns the key releases the paste queue owes the
  /// matrix, so no key stays down.
  func cancelAll() -> [TextPasteQueue.KeyEvent] {
    var events: [TextPasteQueue.KeyEvent] = []
    paste.cancel { events.append($0) }
    tapeAutoBoot.cancel()
    memoryImageBoot.cancel()
    return events
  }

  // MARK: Tape > Auto Boot

  func startTapeAutoBoot() {
    tapeAutoBoot.start()
  }

  var isTapeAutoBootActive: Bool { tapeAutoBoot.isActive }

  func cancelTapeAutoBoot() {
    tapeAutoBoot.cancel()
  }

  /// Advances Auto Boot one frame, typing through the paste queue. Returns
  /// true when it has just given up. Emulation thread, with the queue held.
  func tickTapeAutoBoot(_ pc88: PC88) -> Bool {
    guard tapeAutoBoot.isActive else { return false }
    if let text = tapeAutoBoot.tick(
      motorRunning: pc88.isTapeMotorRunning,
      tapeProgress: pc88.tapeProgress,
      typingIdle: paste.isEmpty,
      screen: { pc88.copyTextAsUnicode() }
    ) {
      paste.enqueue(text)
    }
    if case .failed = tapeAutoBoot.phase { return true }
    return false
  }

  // MARK: Memory image

  func startMemoryImageBoot(image: [UInt8]) {
    memoryImageBoot.start(image: image)
  }

  var isMemoryImageBootActive: Bool { memoryImageBoot.isActive }

  /// Advances a memory-image load one frame: restores the image into
  /// `pc88`, or types through the paste queue. Returns true when it has just
  /// given up. Emulation thread, with the queue held.
  func tickMemoryImageBoot(_ pc88: PC88) -> Bool {
    guard memoryImageBoot.isActive else { return false }
    switch memoryImageBoot.tick(
      typingIdle: paste.isEmpty,
      screen: { pc88.copyTextAsUnicode() }
    ) {
    case .restore(let image):
      pc88.restoreMemoryImage(image)
    case .type(let text):
      paste.enqueue(text)
    case nil:
      break
    }
    return memoryImageBoot.phase == .failed
  }
}
