import Foundation

/// Everything that decides whether the machine runs and what covers its
/// screen, one independent reason per field. `EmulatorViewModel` changes it
/// only through `updateControl(_:)`, which derives the run loop and the Metal
/// view's cover from it, so no caller starts or stops either directly.
///
/// The rules:
/// - An overlay is only a picture. Machine changes (reset, load, launch,
///   step) never wait for one, remove it or edit it; their result shows when
///   it lifts. Overlays do not stack: a reset dissolve or load wave starts
///   only on an uncovered screen, and only the quit dissolve takes over.
///   Only its own id ends an overlay.
/// - The quit sheet is not an overlay. Until it goes it holds the loop and
///   any launch, CD or script request, and save-state loads are refused.
/// - Lifting an overlay never shows what it covered; see
///   `EmulatorMetalView.cover()`.
/// - `wantsToRun` is the intent that Pause/Resume and automation's real-time
///   flag read and set; `loopShouldRun` is what runs right now.
struct MachineControl {
  /// Set by the first `start()`, from `ContentView.onAppear`. Requests that
  /// need a live screen wait for it.
  var hasStarted = false
  /// The user's intent: what Pause/Resume shows and toggles.
  var wantsToRun = false
  /// The quit or close sheet is up. The machine waits, whatever covers it.
  var isQuitSheetUp = false
  /// What covers the screen.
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
