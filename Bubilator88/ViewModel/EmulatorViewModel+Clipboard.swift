import AppKit
import Bubilator88Core

extension EmulatorViewModel {

  /// Copy the current text screen as Unicode text to the general pasteboard.
  ///
  /// The read takes the emulation queue: this runs on the main thread from a menu
  /// command, while the emulation thread is writing text VRAM every frame.
  /// One delayed frame at ⌘C is not worth noticing (`THREADING.md`
  /// §2).
  func copyTextToPasteboard() {
    let text = emu.sync { s in s.pc88.copyTextAsUnicode() }
    let pb = NSPasteboard.general
    pb.clearContents()
    pb.setString(text, forType: .string)
  }

  /// Enqueue the clipboard text as simulated keystrokes.
  func pasteTextFromPasteboard() {
    guard let text = NSPasteboard.general.string(forType: .string),
          !text.isEmpty else { return }
    pasteQueueLock.lock()
    pasteQueue.enqueue(text)
    pasteQueueLock.unlock()
  }

  /// Whether the paste queue has nothing left to type. Takes the lock: the
  /// emulation thread drains the queue every frame.
  func pasteQueueIsEmpty() -> Bool {
    pasteQueueLock.lock()
    defer { pasteQueueLock.unlock() }
    return pasteQueue.isEmpty
  }

  /// Cancel any in-flight paste. Called from keyboard handlers (ESC) and reset.
  /// Any keys the queue had pressed down are released here so the emulator's
  /// keyboard matrix doesn't end up with a stuck key after the cancel.
  ///
  /// The releases are posted, not applied: ESC arrives with the loop running,
  /// and the matrix belongs to the emulation thread. Posting also keeps a
  /// release behind the press the emulation thread may be applying this frame.
  func cancelPasteQueue() {
    var events: [TextPasteQueue.KeyEvent] = []
    pasteQueueLock.lock()
    pasteQueue.cancel { events.append($0) }
    // Whatever cancels typing cancels Auto Boot and a memory-image load with
    // it: ESC, a reset, a state load.
    tapeAutoBoot.cancel()
    memoryImageBoot.cancel()
    pasteQueueLock.unlock()

    for event in events {
      if event.down { pressKey(event.key) } else { releaseKey(event.key) }
    }
  }

  /// Advance the paste queue by one logical frame. Called from
  /// `runFrameForMetal()` before the machine tick.
  /// Drain one tick of the paste queue into the matrix.
  ///
  /// Runs on the emulation thread inside the frame, so the keys are applied
  /// directly rather than posted — they are already at the frame boundary, and
  /// injected keys must not be captured by a script recording.
  nonisolated func tickPasteQueue(_ s: EmulationState) {
    var events: [TextPasteQueue.KeyEvent] = []
    pasteQueueLock.lock()
    pasteQueue.tick { events.append($0) }
    pasteQueueLock.unlock()

    for event in events {
      apply(event.down ? .pressKey(event.key, record: false)
        : .releaseKey(event.key, record: false), to: s.pc88)
    }
  }
}
