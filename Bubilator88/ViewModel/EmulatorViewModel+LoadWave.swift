import AppKit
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

  /// A load about to happen, holding the loop and the frame from before it.
  struct PendingLoadWave {
    fileprivate let viewModel: EmulatorViewModel
    fileprivate let id: UUID
    fileprivate let before: LoadWaveFrame

    /// Puts the wave on screen once the state is in. `applySaveState` has
    /// rendered and published the loaded frame by then.
    func play() {
      guard let after = viewModel.rawLoadWaveFrame() else {
        abandon()
        return
      }
      let id = id
      viewModel.loadWave = LoadWave(id: id, before: before, after: after)
      // Nothing is presented until the wave ends: the overlay's first draw
      // can lag (it compiles shaders), and a frame presented under it before
      // then would flash the loaded screen. The loaded frame only goes to the
      // texture and the AI upscaler, for the filtered capture.
      viewModel.captureFilteredLoadedFrame(id: id, attemptsLeft: 10)
      // The view's onFinish ends the wave; this only rescues a held machine
      // if that never arrives.
      DispatchQueue.main.asyncAfter(deadline: .now() + LoadWaveStyle.duration + 1.0) { [weak viewModel] in
        viewModel?.finishLoadWave(id)
      }
    }

    /// The load failed: give the machine back without a wave.
    func abandon() {
      viewModel.dismissLoadWave()
      if viewModel.leaveTransition(.loadWave(id)) == true {
        viewModel.resumeAfterTransition()
      }
    }
  }

  /// Whether a load wave holds the machine.
  var isPlayingLoadWave: Bool {
    if case .transition(let transition) = runState, case .loadWave = transition.kind {
      return true
    }
    return false
  }

  /// Captures the frame on screen and parks the loop for a load with a wave,
  /// or returns nil to load without one.
  func beginLoadWave() -> PendingLoadWave? {
    guard Settings.shared.loadAnimationEnabled, dissolveSession == nil, !isInTransition,
          let before = filteredLoadWaveFrame() ?? rawLoadWaveFrame() else { return nil }
    let id = UUID()
    // The screen stays on the frame from before the load until the wave
    // reveals the new one; see `dismissLoadWave()`.
    metalView?.holdPresentation()
    beginTransition(.loadWave(id))
    return PendingLoadWave(viewModel: self, id: id, before: before)
  }

  /// The wave has played out: present the loaded frame under it, take it off
  /// screen and give the machine back.
  func finishLoadWave(_ id: UUID) {
    guard loadWave?.id == id else { return }
    dismissLoadWave()
    if leaveTransition(.loadWave(id)) == true { resumeAfterTransition() }
  }

  /// Takes the wave off screen. Every way a wave ends comes through here, so
  /// the Metal view's hold always ends: it presents the loaded frame (and its
  /// finished AI upscale) before the overlay goes, or removing the overlay
  /// would uncover the frame from before the load.
  func dismissLoadWave() {
    metalView?.releasePresentation()
    loadWave = nil
  }

  /// Replaces the wave's raw "after" frame with the filtered one once the
  /// filter has drawn it, checking every 50 ms. Keeps the raw frame if the
  /// filter does not catch up in time. Each check stages the frame again,
  /// which resubmits it if the AI upscaler dropped it while busy.
  private func captureFilteredLoadedFrame(id: UUID, attemptsLeft: Int) {
    guard loadWave?.id == id, videoFilter != .none, let metalView else { return }
    metalView.stageLatestFrame()
    if metalView.isFilteredOutputCurrent {
      if let frame = filteredLoadWaveFrame() { loadWave?.after = frame }
      return
    }
    guard attemptsLeft > 0 else { return }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
      self?.captureFilteredLoadedFrame(id: id, attemptsLeft: attemptsLeft - 1)
    }
  }

  private func filteredLoadWaveFrame() -> LoadWaveFrame? {
    guard videoFilter != .none, let image = metalView?.captureFilteredImage() else { return nil }
    return LoadWaveFrame(image: NSImage(cgImage: image, size: NSSize(width: 640, height: 400)),
                         isFiltered: true)
  }

  fileprivate func rawLoadWaveFrame() -> LoadWaveFrame? {
    makeDissolveSnapshot().map { LoadWaveFrame(image: $0, isFiltered: false) }
  }
}
