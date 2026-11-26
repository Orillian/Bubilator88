import AppKit
import DistortionWavesKit
import MetalKit

extension EmulatorViewModel {
  /// A picture the load wave carries the screen from or to.
  struct LoadWaveFrame {
    let image: NSImage
    /// Captured through the active video filter at display size, rather than
    /// the raw 640×400 frame.
    let isFiltered: Bool
  }

  /// The frames a save-state load's distortion wave carries the screen
  /// between. `runState` holds a `.loadWave` transition with the same id while
  /// it plays, so the frame after the load is still the one on screen when the
  /// wave clears.
  struct LoadWave: Identifiable {
    let id: UUID
    let before: LoadWaveFrame
    /// Starts as the raw frame and becomes the filtered one once the filter
    /// (AI upscaling, asynchronously) has drawn it. The wave shows it only
    /// after its anticipation, so the swap is not seen.
    var after: LoadWaveFrame
  }

  /// Runs `load` under a wave from the frame on screen to the one it leaves,
  /// or plainly when the setting or another animation rules a wave out.
  /// `load` must render and publish the new frame, as `applySaveState` does.
  func withLoadWave(_ load: () throws -> Void) rethrows {
    guard Settings.shared.loadAnimationEnabled, dissolveSession == nil, !isInTransition,
          let before = filteredLoadWaveFrame() ?? rawLoadWaveFrame() else {
      return try load()
    }
    let id = UUID()
    // Nothing reaches the screen until the wave reveals the new frame: the
    // overlay's first draw can lag (it compiles shaders), and a frame
    // presented under it before then would flash. See `dismissLoadWave()`.
    metalView?.holdPresentation()
    beginTransition(.loadWave(id))
    do {
      try load()
    } catch {
      finishLoadWave(id)
      throw error
    }
    // `load` may have interrupted the wave by starting or stopping the machine.
    guard runState.transition?.kind == .loadWave(id), let after = rawLoadWaveFrame() else {
      finishLoadWave(id)
      return
    }
    loadWave = LoadWave(id: id, before: before, after: after)
    // The view's onFinish ends the wave. The deadline only rescues a held
    // machine if the view never appears or never finishes, with room for a
    // slow first shader compile.
    let deadline = ContinuousClock.now + .seconds(DistortionWaveStyle.saveStateLoad.duration + 3)
    loadWaveTask = Task { [weak self] in
      await self?.captureFilteredLoadedFrame()
      guard (try? await Task.sleep(until: deadline)) != nil else { return }
      self?.finishLoadWave(id)
    }
  }

  /// Ends the wave `id`: present the loaded frame, take the overlay off and
  /// give the machine back. Does nothing once something else has ended it.
  func finishLoadWave(_ id: UUID) {
    guard runState.transition?.kind == .loadWave(id) else { return }
    dismissLoadWave()
    if leaveTransition(.loadWave(id)) == true { resumeAfterTransition() }
  }

  /// Takes the wave off screen. Every way a wave ends comes through here, so
  /// the Metal view's hold always ends: it presents the loaded frame (and its
  /// finished AI upscale) before the overlay goes, or removing the overlay
  /// would uncover the frame from before the load.
  func dismissLoadWave() {
    loadWaveTask?.cancel()
    loadWaveTask = nil
    metalView?.releasePresentation()
    loadWave = nil
  }

  /// Replaces the wave's raw "after" frame with the filtered one once the
  /// filter has drawn it, checking every 50 ms for half a second. Each check
  /// stages the frame again, which resubmits it if the AI upscaler dropped it
  /// while busy. Keeps the raw frame if the filter does not catch up.
  private func captureFilteredLoadedFrame() async {
    guard videoFilter != .none, let metalView else { return }
    // `Task.sleep` notices a cancel only while sleeping; check after it too.
    for _ in 0...10 where !Task.isCancelled {
      metalView.stageLatestFrame()
      if metalView.isFilteredOutputCurrent {
        if let frame = filteredLoadWaveFrame(phosphor: false) { loadWave?.after = frame }
        return
      }
      try? await Task.sleep(for: .milliseconds(50))
    }
  }

  private func filteredLoadWaveFrame(phosphor: Bool = true) -> LoadWaveFrame? {
    guard videoFilter != .none,
          let image = metalView?.captureFilteredImage(phosphor: phosphor) else { return nil }
    return LoadWaveFrame(image: NSImage(cgImage: image, size: NSSize(width: 640, height: 400)),
                         isFiltered: true)
  }

  private func rawLoadWaveFrame() -> LoadWaveFrame? {
    makeDissolveSnapshot().map { LoadWaveFrame(image: $0, isFiltered: false) }
  }
}
