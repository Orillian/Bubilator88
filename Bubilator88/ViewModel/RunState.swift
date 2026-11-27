import Foundation

/// Who holds the run loop. Only `start()`, `stop()` and the transition
/// methods change it. Read it as `wantsToRun` (the user's intent: what
/// Pause/Resume shows) or `isLoopActive` (frames executing now).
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

  /// Whether the quit or close sheet is up.
  var isQuitting: Bool { transition?.kind == .quitDissolve }
}

/// A screen animation that parks the run loop while it plays. `start()` and
/// `stop()` interrupt it.
struct ScreenTransition: Equatable {
  enum Kind: Equatable {
    /// A save-state load, carried from the old frame to the new one.
    case loadWave(UUID)
    /// The screen dissolving while the quit or close sheet is up.
    case quitDissolve
  }

  var kind: Kind
  /// Whether the machine runs again when the animation ends normally.
  var resumesRunning: Bool
}
