import Bubilator88Core
import Dispatch

/// State that belongs to the emulation thread.
///
/// Code reaches it only through `EmulationQueue`'s `sync` and `async`, as the
/// closure's argument, so touching it without the queue does not compile. Before this
/// type, such state sat on the view model as `nonisolated(unsafe)`, which also
/// switched off the compiler's check from the main side (`THREADING.md` §2).
/// Functions on the emulation thread receive it from the step that took the
/// queue, as `s`.
///
/// Deliberately not `Sendable`, so `sync` cannot return it and a detached task
/// cannot take it. Code can still store it, or capture it in a closure that
/// outlives `sync` (a `Task`, a `DispatchQueue.main.async` block), and the
/// compiler says nothing. Nothing may: the state would then be touched without
/// the queue. The same goes for `pc88`, which the core declares
/// `@unchecked Sendable`, so even returning it from `sync` compiles.
///
/// The view model's emulation-thread state moved in here one group at a time:
/// rewind first, then script playback and recording, rendering, and finally the
/// machine itself (`VIEWMODEL_STRUCTURE.md` step 2).
nonisolated final class EmulationState {
  /// The emulated machine. The debugger and development tools reach its
  /// internals through the `@_spi(Debug)` members (PC88+Debug.swift).
  let pc88: PC88

  /// The enabled cheat groups of the active set, run by `applyCheats(_:)` each
  /// frame (`EmulatorViewModel+Cheats.swift`).
  var activeCheatCodes: [[PATCode]] = []

  /// Rewind snapshots and their pacing (`EmulatorViewModel+Rewind.swift`).
  var rewind = RewindRing()

  /// The frame the loop draws and the counters that pace what it sends out
  /// (`EmulatorViewModel+Rendering.swift`).
  var render = RenderState()

  /// The main thread's display and feedback settings, as the loop last saw
  /// them. Kept out of `render`, so a call that writes `&s.render.pixels` can
  /// still read them as arguments.
  var loopSettings = LoopSettings()

  /// Whether the machine is only loading, and so may run ahead
  /// (`runLoadFastForward(_:keeping:)`).
  var loadFastForward = LoadFastForward()

  /// Script playback and operation recording
  /// (`EmulatorViewModel+Script.swift`, `+ScriptRecord.swift`).
  var script = ScriptSession()

  init(machine: PC88) {
    pc88 = machine
  }
}

/// The emulation queue, together with the state only it may touch.
///
/// Every machine access is serialized on its queue, the run loop included:
/// the emulation step runs on `EmulationLoop`'s thread and takes the queue for
/// each tick, which keeps the main thread's `sync` and `async` work (menu
/// commands, settings, the debugger window, AI tools) off the running machine.
///
/// From the main thread, `sync` is a real cross-thread wait of up to one
/// machine frame, so heavy operations `stop()` the loop first. Nothing the
/// step reaches may block on the main thread either: main → emulation may
/// wait, emulation → main must always be `async`.
///
/// `@unchecked Sendable`: `state` is read and written only on `queue`.
nonisolated final class EmulationQueue: @unchecked Sendable {
  /// The serial queue. Private, so the state is reached only through the
  /// methods below.
  private let queue: DispatchQueue

  private let state: EmulationState

  /// Takes over `machine`. The caller must not keep it: from here on it is
  /// reached only through the queue.
  init(label: String, machine: PC88) {
    queue = DispatchQueue(label: label, qos: .userInteractive)
    state = EmulationState(machine: machine)
  }

  /// Runs `body` with the emulation state, under the queue.
  ///
  /// The result has to be `Sendable`, which keeps the state itself from being
  /// returned. It does not keep the machine in: the core declares `PC88`
  /// `@unchecked Sendable`, so `sync { $0.pc88 }` compiles. Nothing may return
  /// it, or anything else that holds it. From the main thread this waits up to one machine frame. Do not
  /// call it from anything an emulation step reaches: the queue is serial, and
  /// taking it again deadlocks. The step hands its `s` down instead.
  func sync<T: Sendable>(_ body: (EmulationState) throws -> T) rethrows -> T {
    try queue.sync { try body(state) }
  }

  /// Runs `body` with the emulation state, under the queue, without waiting.
  ///
  /// For writes the caller does not need to see land (a debug mask, a setting
  /// the next frame picks up) and for reads whose result goes back to the main
  /// thread by itself.
  func async(_ body: @escaping @Sendable (EmulationState) -> Void) {
    queue.async { [self] in body(state) }
  }

  /// Runs `body` with the machine, under the queue, and returns whatever it
  /// returns. For `AppAutomationHost` alone.
  ///
  /// Unlike `sync`, the result need not be `Sendable`: the core's public
  /// `AutomationHost.withMachine` places no bound on it, and this keeps that
  /// API as it is. The price is that a non-`Sendable` result can carry
  /// machine state out of the queue unchecked. Nothing else may use it
  /// (`THREADING.md` §2).
  func withMachineForAutomation<T>(_ body: (PC88) throws -> T) rethrows -> T {
    try queue.sync { try body(state.pc88) }
  }

  /// Traps in DEBUG builds unless the caller runs on the queue: on the
  /// emulation thread inside a step, or inside a `sync` or `async` block.
  ///
  /// For code that is handed the machine rather than the state, where the
  /// compiler cannot tell whether it came through the queue.
  func assertOnQueue() {
    #if DEBUG
    dispatchPrecondition(condition: .onQueue(queue))
    #endif
  }
}
