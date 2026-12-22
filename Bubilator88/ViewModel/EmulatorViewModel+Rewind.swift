import Foundation
import CoreGraphics
import Bubilator88Core

/// One queued snapshot. `state` is LZ4-compressed bytes (≈3-5x smaller
/// than raw save-state output for typical PC-88 RAM contents — most of
/// main RAM and GVRAM is zero or repeating patterns). `thumbnail` is a
/// 160×100 RGBA preview captured from the pixel buffer at push time;
/// stored as a CGImage so SwiftUI can render it without re-decoding.
nonisolated struct RewindSnapshot: Sendable {
  let state: Data
  let thumbnail: CGImage?
}

/// The rewind snapshots and the counters that pace them.
///
/// Emulation-thread state: it lives in `EmulationState`, so it is reached only
/// inside `EmulationQueue.sync`. The loop pushes and pops snapshots; the main
/// thread clears the ring and starts and ends a hold under the queue. What the
/// UI shows (`rewindSnapshotCount`, `rewindFrozenThumbnails`) stays on the view
/// model, mirrored from here.
nonisolated struct RewindRing {
  /// Snapshot interval in emulated frames at 60 fps (30 frames ≒ 0.5s).
  static let snapshotInterval = 30

  /// Maximum number of snapshots retained (60 × 0.5s = 30s window).
  static let capacity = 60

  /// One `stepRewindBack` per N emulation-loop ticks. Lower = faster rewind.
  /// 4 ≈ 7.5 game-seconds per wall second at 60fps with 0.5s snapshot
  /// interval — enough that the strip animates visibly instead of
  /// blowing through the entire 30s window in a single second.
  static let stepDivider = 4

  /// Oldest at index 0.
  private var snapshots: [RewindSnapshot] = []

  /// Frames counted toward the next snapshot.
  private var frameCounter = 0

  /// Counts down loop ticks between snapshot pops during reverse playback.
  private var stepCounter = 0

  /// Whether reverse playback drives the loop: the loop's copy of
  /// `isRewinding`, which is `@Observable` UI state and stays on the main
  /// thread. Both flip in the same `emu.sync` block.
  private(set) var isActive = false

  var count: Int { snapshots.count }

  var oldest: RewindSnapshot? { snapshots.first }

  /// The snapshots' thumbnails, oldest first, for the strip overlay.
  var thumbnails: [CGImage] { snapshots.compactMap(\.thumbnail) }

  /// Drop every snapshot and restart both counters. The hold, if any, goes on:
  /// ending it is `endHold()`.
  mutating func clear() {
    snapshots.removeAll(keepingCapacity: true)
    frameCounter = 0
    stepCounter = 0
  }

  /// Count one emulated frame. Returns whether a snapshot is due on it.
  mutating func countFrame() -> Bool {
    frameCounter += 1
    if frameCounter < Self.snapshotInterval { return false }
    frameCounter = 0
    return true
  }

  /// Append a snapshot, dropping the oldest once the ring is full.
  mutating func push(_ snapshot: RewindSnapshot) {
    if snapshots.count >= Self.capacity {
      snapshots.removeFirst()
    }
    snapshots.append(snapshot)
  }

  mutating func popLast() -> RewindSnapshot? {
    snapshots.popLast()
  }

  /// Start reverse playback. The first tick pops a snapshot at once.
  mutating func beginHold() {
    stepCounter = 0
    isActive = true
  }

  mutating func endHold() {
    isActive = false
  }

  /// Count one loop tick of reverse playback. Returns whether it pops a
  /// snapshot.
  mutating func countHoldTick() -> Bool {
    if stepCounter <= 0 {
      stepCounter = Self.stepDivider - 1
      return true
    }
    stepCounter -= 1
    return false
  }
}

/// Rewind.
///
/// Periodically pushes a save-state snapshot to an in-memory ring
/// buffer. Three activation paths:
///
/// - **Hold ⌘Z** (Phase 2): pop one snapshot every few emulation-loop ticks
///   and load it, producing reverse-playback. A thumbnail strip overlay
///   (Phase 3) shows the buffered timeline shrinking from the right.
/// - **Menu click** (Phase 1 fallback): jump directly to the oldest
///   snapshot in one shot.
///
/// The ring buffer (`RewindRing`) is touched from both sides of the emulation
/// thread split: the loop pushes and pops snapshots, the main thread clears it
/// and starts / stops hold mode. It lives in `EmulationState`, so every access
/// goes through `emu.sync`, and the `@Observable` counters the UI binds to are
/// written back on the main thread.
extension EmulatorViewModel {

  // MARK: - Tunables

  /// Thumbnail dimensions used by the strip overlay.
  nonisolated static let rewindThumbnailWidth: Int = 160
  nonisolated static let rewindThumbnailHeight: Int = 100

  // MARK: - Public API

  /// True when at least one snapshot is queued.
  var canRewind: Bool {
    rewindSnapshotCount > 0
  }

  /// Approximate seconds of history currently buffered.
  ///
  /// Reads the mirrored count rather than the ring buffer itself: these are
  /// evaluated from SwiftUI on the main thread, while the buffer belongs to
  /// the emulation loop.
  var rewindSecondsAvailable: Double {
    Double(rewindSnapshotCount * RewindRing.snapshotInterval) / 60.0
  }

  /// Approximate seconds the user has rewound since pressing the
  /// rewind key. Drives the strip overlay's "now" label.
  var rewindSecondsRewound: Double {
    let popped = max(0, rewindStartSnapshotCount - rewindSnapshotCount)
    return Double(popped * RewindRing.snapshotInterval) / 60.0
  }

  /// Wipe the buffer. Call when the timeline is invalidated by reset,
  /// save-state load, or disk mount/eject. Also resets all hold-mode
  /// transient state so a subsequent rewind starts from a clean slate, and
  /// the load fast forward, which judged the old timeline.
  ///
  /// Always called from the main thread, and never from inside an emulation queue
  /// block, so taking the queue here is safe.
  func clearRewindBuffer() {
    emu.sync { s in
      s.rewind.clear()
      s.loadFastForward.reset()
      rewindStartSnapshotCount = 0
    }
    rewindSnapshotCount = 0
    rewindFrozenThumbnails.removeAll(keepingCapacity: true)
  }

  /// Called once per emulated frame by the emulation loop (`finishFrame(_:)`).
  /// Pushes a snapshot at `RewindRing.snapshotInterval` cadence; cheap when not
  /// on a snapshot frame (just an integer increment).
  nonisolated func recordRewindSnapshotIfNeeded(_ s: EmulationState) {
    // Don't capture during recording sessions — rewinding mid-recording
    // would desync the wall-clock timeline. The atomic flags, not the
    // `@Observable` properties: this runs on the emulation thread. Checked
    // before counting the frame, so recording holds the cadence where it was.
    if videoRecorder.isRecordingFlag || audioRecorder.isRecordingFlag { return }

    guard s.rewind.countFrame() else { return }

    let raw = Data(s.pc88.createSaveState())
    let compressed = (try? (raw as NSData).compressed(using: .lz4) as Data) ?? raw
    let thumb = captureRewindThumbnail(of: s.render.pixels)
    s.rewind.push(RewindSnapshot(state: compressed, thumbnail: thumb))
    publishRewindSnapshotCount()
  }

  // MARK: - Phase 2: hold-to-rewind

  /// Begin reverse playback. Called on rewind-key keyDown. Idempotent.
  /// Mutes audio (`isRewinding = true`) and lets the emulation loop
  /// switch to `stepRewindBack()` on its next tick.
  func startRewindHold() {
    if isRewinding { return }
    if !allows(.state) { return }
    if !isLoopActive { return }  // no running loop = nothing to rewind into
    if videoRecorder.isRecording || audioRecorder.isRecording { return }
    if rewindSnapshotCount == 0 { return }
    preRewindVolume = volume
    audio.setVolume(0)
    let frozen: [CGImage] = emu.sync { s in
      s.rewind.beginHold()  // step on the first frame, then count down
      rewindStartSnapshotCount = s.rewind.count  // baseline for elapsed readout
      // The loop reads its copy of `isRewinding` every frame, so the two flip
      // together under the queue. The write still executes on the calling
      // (main) thread, which is what `@Observable` requires.
      isRewinding = true
      return s.rewind.thumbnails
    }
    rewindSnapshotCount = rewindStartSnapshotCount
    rewindFrozenThumbnails = frozen
    rewindSound.start(volume: volume)
  }

  /// End reverse playback. Restores audio, releases held PC-88 keys
  /// (matrix is whatever the loaded snapshot had — probably stale
  /// relative to what the user is physically holding), and clears
  /// remaining snapshots since they predate the new "current" state.
  func stopRewindHold() {
    if !isRewinding { return }
    emu.sync { s in
      isRewinding = false
      s.rewind.endHold()
    }
    rewindSound.stop()
    audio.setVolume(preRewindVolume)
    releaseAllKeys()
    clearRewindBuffer()
  }

  /// Pop the most-recent snapshot and load it. Called by the emulation
  /// loop while `RewindRing.isActive` is set. When the buffer is
  /// exhausted the emulator simply freezes on the oldest frame —
  /// the user can then release the key to resume from there.
  ///
  /// **Isolation:** reached only through `runFrameForMetal`, which the
  /// emulation loop already runs inside `emu.sync`. Re-entering the queue
  /// here would deadlock, so the load runs directly under the caller's hold.
  nonisolated func stepRewindBack(_ s: EmulationState) {
    guard let last = s.rewind.popLast() else { return }
    let raw = decompressSnapshotState(last.state)
    try? s.pc88.loadSaveState(Array(raw))
    publishRewindSnapshotCount()
  }

  // MARK: - Phase 1: one-shot rewind (menu click fallback)

  /// Jump the emulator back to the oldest queued snapshot. Buffer is
  /// cleared afterwards so subsequent rewinds don't replay stale states.
  func rewind() {
    if isRewinding { return }  // hold mode is already driving the timeline
    if videoRecorder.isRecording || audioRecorder.isRecording {
      showToast(String(localized: "Rewind unavailable while recording",
                       comment: ""))
      return
    }
    // The ring buffer belongs to the emulation loop, so both the read of the
    // oldest snapshot and the load it feeds happen under the queue.
    guard let oldest = emu.sync({ $0.rewind.oldest }) else {
      showToast(String(localized: "Nothing to rewind", comment: ""))
      return
    }

    let secondsBack = rewindSecondsAvailable
    let savedVolume = volume
    audio.setVolume(0)
    let raw = decompressSnapshotState(oldest.state)
    var loadError: Error?
    emu.sync { s in
      do {
        try s.pc88.loadSaveState(Array(raw))
      } catch {
        loadError = error
      }
    }
    audio.setVolume(savedVolume)
    if loadError != nil {
      showToast(String(localized: "Rewind failed", comment: ""))
      return
    }
    clearRewindBuffer()
    releaseAllKeys()
    // The restored state carries its own cassette contents, so the mount may
    // have changed. Refresh under the queue rather than letting the UI read the
    // deck, and rather than waiting on the 4Hz sampler.
    isTapeMounted = emu.sync { s in s.pc88.isTapeLoaded }
    if !isLoopActive { renderScreen() }

    let fmt = String(localized: "Rewound %.1fs", comment: "")
    showToast(String(format: fmt, secondsBack))
  }

  // MARK: - Helpers

  /// Mirror the ring-buffer depth into the `@Observable` counter the menus and
  /// the strip overlay bind to. Called from the emulation thread, so the write
  /// hops to the main thread — SwiftUI observation is not thread-safe.
  ///
  /// The depth is re-read under the emulation queue once the hop lands rather than
  /// carried across it. A `clearRewindBuffer()` that runs in between would
  /// otherwise be overwritten by this stale count, leaving the Rewind menu
  /// enabled over an empty buffer.
  nonisolated func publishRewindSnapshotCount() {
    Task { @MainActor [weak self] in
      guard let self else { return }
      self.rewindSnapshotCount = self.emu.sync { $0.rewind.count }
    }
  }

  nonisolated private func decompressSnapshotState(_ data: Data) -> Data {
    // Snapshots before any compression-failure fallback are stored
    // raw; NSData.decompressed throws on malformed input, so on
    // failure we treat the bytes as already-decompressed.
    (try? (data as NSData).decompressed(using: .lz4) as Data) ?? data
  }

  /// Capture a 160×100 RGBA thumbnail from the loop's current frame.
  /// The pixel buffer is RGBA premultiplied-last; we draw it scaled
  /// into a fresh CGContext so the result is a standalone CGImage
  /// (no shared backing with the live framebuffer).
  nonisolated private func captureRewindThumbnail(of pixels: [UInt8]) -> CGImage? {
    let srcWidth = 640
    let srcHeight = 400
    let dataProvider = CGDataProvider(data: Data(pixels) as CFData)
    guard let provider = dataProvider,
          let fullImage = CGImage(
            width: srcWidth, height: srcHeight,
            bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: srcWidth * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil,
            shouldInterpolate: false, intent: .defaultIntent
          ) else { return nil }

    let w = Self.rewindThumbnailWidth
    let h = Self.rewindThumbnailHeight
    guard let ctx = CGContext(
      data: nil, width: w, height: h,
      bitsPerComponent: 8, bytesPerRow: w * 4,
      space: CGColorSpaceCreateDeviceRGB(),
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }
    ctx.interpolationQuality = .low
    ctx.draw(fullImage, in: CGRect(x: 0, y: 0, width: w, height: h))
    return ctx.makeImage()
  }
}
