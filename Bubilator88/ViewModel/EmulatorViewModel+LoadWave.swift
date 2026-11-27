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
  /// between, while a `.loadWave` transition with the same id holds the loop.
  struct LoadWave: Identifiable {
    let id: UUID
    let before: LoadWaveFrame
    /// Starts as the raw frame and becomes the filtered one once the filter
    /// (AI upscaling, asynchronously) has drawn it. The wave shows it only
    /// after its anticipation, so the swap is not seen.
    var after: LoadWaveFrame
  }

  /// Runs `load` under a wave from the frame on screen to the one it leaves.
  /// `load` must render and publish the new frame, as `applySaveState` does.
  func withLoadWave(_ load: () throws -> Void) rethrows {
    guard Settings.shared.loadAnimationEnabled, dissolveSession == nil,
          let before = filteredLoadWaveFrame() ?? rawLoadWaveFrame() else {
      return try load()
    }
    let id = UUID()
    beginTransition(.loadWave(id))
    metalView?.holdPresentation()
    do {
      try load()
    } catch {
      finishLoadWave(id)
      throw error
    }
    // `load` may have interrupted the wave.
    guard runState.transition?.kind == .loadWave(id), let after = rawLoadWaveFrame() else {
      finishLoadWave(id)
      return
    }
    loadWave = LoadWave(id: id, before: before, after: after)
    // A backstop for a view that never finishes, with room for a slow first
    // shader compile.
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
  /// the hold always ends; the loaded frame is presented before the overlay
  /// goes, or removing it would uncover the old one.
  func dismissLoadWave() {
    loadWaveTask?.cancel()
    loadWaveTask = nil
    metalView?.releasePresentation()
    loadWave = nil
  }

  /// Replaces the raw "after" frame with the filtered one once the filter
  /// catches up, checking every 50 ms while the wave plays. Staging again
  /// resubmits a frame the busy AI upscaler dropped.
  private func captureFilteredLoadedFrame() async {
    guard videoFilter != .none, let metalView else { return }
    let checks = Int(DistortionWaveStyle.saveStateLoad.duration / 0.05)
    for _ in 0..<checks where !Task.isCancelled {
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
