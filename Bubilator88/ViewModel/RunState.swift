import Foundation

/// Who holds the run loop. `EmulatorViewModel.runState` is the single source
/// of truth for whether the machine runs; only `start()`, `stop()` and the
/// screen-transition methods change it.
///
/// Read it through the two questions callers actually ask:
/// `wantsToRun` (the user's intent: what Pause/Resume shows, and what anything
/// that pauses around its own work must hand back) and `isLoopActive` (whether
/// frames are executing right now).
enum RunState: Equatable {
  /// Before `ContentView` brings the machine up for the first time. Requests
  /// that need a live screen are held until then.
  case notStarted
  case stopped
  case running
  /// A screen animation holds the loop parked and hands it back when it ends.
  case transition(ScreenTransition)

  /// The animation holding the loop, if any.
  var transition: ScreenTransition? {
    if case .transition(let transition) = self { transition } else { nil }
  }
}

/// A screen animation that parks the run loop while it plays.
///
/// Anything that starts or stops the machine meanwhile interrupts it: the
/// animation is taken off screen, its pending work is settled, and the
/// interrupting call decides what runs next.
struct ScreenTransition: Equatable {
  enum Kind: Equatable {
    /// A save-state load, carried from the old frame to the new one.
    case loadWave(UUID)
    /// The first part of a reset dissolve, before the reset itself runs.
    case resetDissolve
    /// The screen dissolving while the quit or close sheet is up.
    case quitDissolve
  }

  var kind: Kind
  /// Whether the machine runs again when the animation ends normally.
  var resumesRunning: Bool
}
