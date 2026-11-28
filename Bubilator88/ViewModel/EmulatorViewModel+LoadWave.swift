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
  /// between. The machine waits while it is the overlay.
  struct LoadWave: Identifiable {
    let id: UUID
    let before: LoadWaveFrame
    /// Nil while the load runs, then the raw loaded frame, then the filtered
    /// one once the filter (AI upscaling, asynchronously) has drawn it. The
    /// wave shows it only after its anticipation, so the swap is not seen.
    var after: LoadWaveFrame?
  }

  /// Runs `load` under a wave from the frame on screen to the one it leaves.
  /// `load` must render and publish the new frame, as `applySaveState` does.
  func withLoadWave(_ load: () throws -> Void) rethrows {
    guard Settings.shared.loadAnimationEnabled, control.overlay == nil,
          let before = filteredLoadWaveFrame() ?? rawLoadWaveFrame() else {
      return try load()
    }
    let id = UUID()
    // Up before the load, so the machine waits and its new frame stays covered.
    updateControl { $0.overlay = .loadWave(LoadWave(id: id, before: before)) }
    do {
      try load()
    } catch {
      endOverlay(id)
      throw error
    }
    updateLoadWave(id) { $0.after = rawLoadWaveFrame() }
    // A backstop for a view that never finishes, with room for a slow first
    // shader compile.
    let deadline = ContinuousClock.now + .seconds(DistortionWaveStyle.saveStateLoad.duration + 3)
    Task { [weak self] in
      await self?.captureFilteredLoadedFrame(for: id)
      try? await Task.sleep(until: deadline)
      self?.endOverlay(id)
    }
  }

  /// Changes wave `id`, unless another overlay has replaced it.
  private func updateLoadWave(_ id: UUID, _ change: (inout LoadWave) -> Void) {
    guard case .loadWave(var wave) = control.overlay, wave.id == id else { return }
    change(&wave)
    updateControl { $0.overlay = .loadWave(wave) }
  }

  /// Replaces the raw "after" frame with the filtered one once the filter
  /// catches up, checking every 50 ms while the wave plays. Rendering again
  /// resubmits a frame the busy AI upscaler dropped.
  private func captureFilteredLoadedFrame(for id: UUID) async {
    guard videoFilter != .none, let metalView else { return }
    let checks = Int(DistortionWaveStyle.saveStateLoad.duration / 0.05)
    for _ in 0..<checks {
      guard control.overlay?.id == id else { return }
      metalView.representNow()
      if metalView.isFilteredOutputCurrent {
        if let frame = filteredLoadWaveFrame(phosphor: false) { updateLoadWave(id) { $0.after = frame } }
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
