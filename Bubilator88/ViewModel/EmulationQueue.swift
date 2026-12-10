import Dispatch

/// State that belongs to the emulation thread.
///
/// Code reaches it only through `EmulationQueue.sync`, as the closure's
/// argument, so touching it without the queue does not compile. Before this
/// type, such state sat on the view model as `nonisolated(unsafe)`, which also
/// switched off the compiler's check from the main side (`THREADING.md` §2).
/// Functions on the emulation thread receive it from the step that took the
/// queue, as `s`.
///
/// Deliberately not `Sendable`, so `sync` cannot return it and a detached task
/// cannot take it. Code can still store it, or capture it in a closure that
/// outlives `sync` (a `Task`, a `DispatchQueue.main.async` block), and the
/// compiler says nothing. Nothing may: the state would then be touched without
/// the queue.
///
/// The view model's emulation-thread state moves in here one group at a time:
/// rewind first, then script playback and recording, rendering, and finally the
/// machine itself (`VIEWMODEL_STRUCTURE.md` step 2).
nonisolated final class EmulationState {
  /// Rewind snapshots and their pacing (`EmulatorViewModel+Rewind.swift`).
  var rewind = RewindRing()

  /// Script playback and operation recording
  /// (`EmulatorViewModel+Script.swift`, `+ScriptRecord.swift`).
  var script = ScriptSession()
}

/// The emulation queue, together with the state only it may touch.
///
/// `@unchecked Sendable`: `state` is read and written only inside `queue.sync`.
nonisolated final class EmulationQueue: @unchecked Sendable {
  /// The serial queue every `Machine` toucher takes, the emulation thread
  /// included.
  ///
  /// The view model exposes it as `emuQueue` for the code whose state has not
  /// moved into `EmulationState` yet. Both must be this one queue, or `sync`
  /// and those callers would stop excluding each other.
  let queue: DispatchQueue

  private let state = EmulationState()

  init(label: String) {
    queue = DispatchQueue(label: label, qos: .userInteractive)
  }

  /// Runs `body` with the emulation state, under the queue.
  ///
  /// The result has to be `Sendable`, which keeps the state itself from being
  /// returned. From the main thread this waits up to one machine frame. Do not
  /// call it from anything an emulation step reaches: the queue is serial, and
  /// taking it again deadlocks. The step hands its `s` down instead.
  func sync<T: Sendable>(_ body: (EmulationState) throws -> T) rethrows -> T {
    try queue.sync { try body(state) }
  }
}
