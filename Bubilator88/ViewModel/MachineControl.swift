import Foundation

/// Everything that decides whether the machine runs and what covers its
/// screen, one independent reason per field. `EmulatorViewModel` changes it
/// only through `updateControl(_:)`, which derives the run loop and the Metal
/// view's cover from it, so no caller starts or stops either directly.
struct MachineControl {
  /// Set by the first `start()`, from `ContentView.onAppear`. Requests that
  /// need a live screen wait for it.
  var hasStarted = false
  /// The user's intent: what Pause/Resume shows and toggles.
  var wantsToRun = false
  /// The quit or close sheet is up. The machine waits, whatever covers it.
  var isQuitSheetUp = false
  /// What covers the screen. Setting one replaces the last.
  var overlay: ScreenOverlay?

  var loopShouldRun: Bool {
    wantsToRun && !isQuitSheetUp && overlay?.freezesMachine != true
  }

  /// Takes overlay `id` off the screen, unless another has replaced it.
  mutating func endOverlay(_ id: UUID) {
    if overlay?.id == id { overlay = nil }
  }
}

/// An animation drawn over the screen.
enum ScreenOverlay {
  case dissolve(EmulatorViewModel.DissolveSession)
  case loadWave(EmulatorViewModel.LoadWave)

  /// Lets a late completion clear only its own overlay.
  var id: UUID {
    switch self {
    case .dissolve(let session): session.id
    case .loadWave(let wave): wave.id
    }
  }

  /// Whether the machine waits for it. A reset dissolve plays over the
  /// booting machine; a quit dissolve holds it until it has reassembled.
  var freezesMachine: Bool {
    switch self {
    case .dissolve(let session): session.trigger == .quit
    case .loadWave: true
    }
  }
}
