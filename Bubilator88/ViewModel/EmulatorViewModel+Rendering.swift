import SwiftUI
import AppKit
import Synchronization
import UniformTypeIdentifiers
@_spi(Debug) import Bubilator88Core
import Logging

// `nonisolated` so the nonisolated snapshot writers can log; `Logger` is Sendable.
nonisolated private let renderLog = Logger(label: "App.Rendering")

// MARK: - Rendering

/// The frame the emulation loop draws, and the counters that pace what it
/// sends out.
///
/// Lives in `EmulationState`: the loop draws into `pixels` every frame, so
/// the main thread copies it out through `emu.sync` only. The Metal view never
/// reads it; it reads the frame `framePublisher` hands over.
nonisolated struct RenderState {
  /// The 640×400 RGBA frame the loop renders into. About 1 MB: draw into it in
  /// place (`&s.render.pixels`) and copy it only to hand it elsewhere. While a
  /// call holds `&s.render.pixels`, nothing else may read `s.render`, which
  /// is one property of a class and traps as a simultaneous access.
  var pixels = [UInt8](repeating: 0, count: PC88.frameBufferSize)

  private var ocrSequence: UInt64 = 0

  /// Order synchronous pause snapshots and asynchronously delivered UI samples.
  mutating func captureOCRFrame(text: String) -> OCRFrame {
    ocrSequence += 1
    return OCRFrame(sequence: ocrSequence, pixels: pixels, text: text)
  }

  /// Next slice of the current frame on the x1 path
  /// (`runFrameSliceForMetal`). 0 means the next tick starts a frame.
  var sliceIndex = 0

  /// Frames since the last UI update.
  private var uiTick = 0

  /// Last frame rate handed to the pacer.
  private var publishedFrameRate = 0.0

  #if DEBUG
  /// Whether the startup text DMA dump (`BUBILATOR88_TEXT_DMA_SNAPSHOT`) has
  /// been written.
  var textDMASnapshotAutoDumped = false
  #endif

  /// Counts a frame, and returns whether the throttled UI update (disk lamps,
  /// tape progress, the OCR sample) is due: every 15th frame, about 4Hz.
  mutating func countUITick() -> Bool {
    uiTick += 1
    guard uiTick >= 15 else { return false }
    uiTick = 0
    return true
  }

  /// Records the machine's frame rate, and returns whether it moved enough
  /// (more than 0.01 Hz) to publish to the main thread.
  mutating func noteFrameRate(_ rate: Double) -> Bool {
    guard abs(rate - publishedFrameRate) > 0.01 else { return false }
    publishedFrameRate = rate
    return true
  }
}

/// Display and feedback settings the emulation loop consults every frame.
///
/// They are main-actor UI state, so the loop reads a snapshot instead of the
/// live properties. `syncLoopSettings()` refreshes it from the main thread
/// whenever one of the inputs changes; a frame that races the update simply
/// uses the previous value.
nonisolated struct LoopSettings: Sendable {
  var debugTextLayerEnabled = true
  var markTextPixels = false
  var hapticEnabled = false
  var autoFastForward = false
}

extension EmulatorViewModel {

  // MARK: - Frame Rendering

  /// `markTextPixels` tags text-layer pixels so the display shader can exempt
  /// them from scanline dimming. Only the on-screen path passes it; snapshot
  /// and export callers leave it off so their pixels stay untouched.
  nonisolated func renderCurrentFrame(
    _ machine: PC88,
    into pixelBuffer: inout [UInt8],
    blinkCursor: Bool,
    debugTextLayerEnabled: Bool = true,
    markTextPixels: Bool = false
  ) {
    machine.render(into: &pixelBuffer, blinkCursor: blinkCursor,
                   textLayerEnabled: debugTextLayerEnabled,
                   markTextPixels: markTextPixels)
  }

  /// One tick of the emulation loop: run `frameCount` machine frames under
  /// the emulation queue, unless the loop was parked in the meantime.
  ///
  /// The `shouldRun` re-check has to happen *inside* the critical section.
  /// `stop()` clears the flag and then joins by taking the queue; without the
  /// re-check, a tick that had already decided to run could queue up behind
  /// that barrier and execute after `stop()` returned.
  ///
  /// **Isolation:** this is the entry point onto the emulation thread, so it
  /// and everything it reaches are `nonisolated` — no main-actor state may be
  /// touched from here without hopping. It takes the queue once, through
  /// `emu.sync`, and hands the emulation state down to whatever needs it.
  nonisolated func runEmulationStep(frameCount: Int) {
    emu.sync { s in
      guard emulationLoop.shouldRun else { return }
      runTick(s, frameCount: frameCount)
    }
  }

  /// The work of one tick. Called with the emulation queue held.
  nonisolated func runTick(_ s: EmulationState, frameCount: Int) {
    // At x1 the frame runs in slices, one per tick, so audio reaches the
    // ring in ~4.5ms pieces spread over the frame instead of one ~18ms
    // burst. The fill level has to cover everything that drains before the
    // next write, so a smaller write is what lets a 20ms buffer hold. Fast
    // forward and rewind keep whole frames: latency doesn't matter there.
    let skipsLoad = canFastForwardLoad(s, frameCount: frameCount)
    if !skipsLoad { s.loadFastForward.reset() }
    let skipping = s.loadFastForward.isActive
    let sliced = frameCount == 1 && !s.rewind.isActive && !skipping
    // Only real-time ticks feed the instant replay buffer; fast-forward and
    // rewind would otherwise splice sped-up or reversed time into it.
    instantReplayRecorder.beginTick(open: sliced)
    if sliced {
      runFrameSliceForMetal(s)
    } else {
      runFrameForMetal(s, frameCount: frameCount)
    }
    // Eight frames may not fit in one tick. Catching up once the load is over
    // would rush the game through the first sound.
    if skipping { emulationLoop.dropBacklog() }
    // Re-pace from the machine itself rather than a fixed 1/60. The frame
    // rate is a function of the monitor and the CRTC parameters, so it
    // changes when software reprograms the CRTC (a 20-row screen on a 24kHz
    // monitor is 56.4Hz, a 25-row one 55.4Hz) — reading it here keeps the
    // pacer correct without the host having to be told.
    fddSound.updateTapeMotor(running: s.pc88.isTapeMotorRunning)
    let rate = s.pc88.frameRate
    if rate > 0 {
      let ticksPerFrame = sliced ? Double(Self.audioSlicesPerFrame) : 1
      emulationLoop.setFrameInterval(1.0 / (rate * ticksPerFrame))
      if s.render.noteFrameRate(rate) {
        Task { @MainActor [weak self] in self?.targetFrameRate = rate }
      }
    }
  }

  /// Run emulation frame(s) and render the result.
  ///
  /// Called on the emulation thread from `runEmulationStep`, which already
  /// holds the emulation queue: taking it again (`emu.sync`) from
  /// anything reachable here deadlocks.
  nonisolated func runFrameForMetal(_ s: EmulationState, frameCount: Int = 1) {
    // Take host input at the frame boundary, before any machine time passes.
    // This is where key presses used to land anyway — the main thread could
    // only run between draws — so the timing is unchanged.
    applyPendingInput(s)
    if s.rewind.isActive {
      // Snapshots sit on frame boundaries; resume forward play at slice 0.
      s.render.sliceIndex = 0
      // Reverse playback at 1/Nth the raw step rate so the buffer
      // doesn't drain in a single wall-clock second.
      if s.rewind.countHoldTick() {
        stepRewindBack(s)
        renderCurrentFrame(s.pc88, into: &s.render.pixels, blinkCursor: false,
                           debugTextLayerEnabled: s.loopSettings.debugTextLayerEnabled,
                           markTextPixels: s.loopSettings.markTextPixels)
        publishFrame(s)
      }
      return
    }
    if s.loadFastForward.isActive {
      runLoadFastForward(s, keeping: frameCount)
    } else {
      for _ in 0..<frameCount {
        runHostFrame(s)
      }
      // Drain audio immediately after emulation, before the potentially
      // expensive pixel rendering step, to minimize ring buffer underruns.
      drainAudio(s)
      noteLoadFrames(s, count: frameCount)
    }
    finishFrame(s)
  }

  // MARK: - Load Fast Forward

  /// Whether the loop may speed up by itself on this tick. Not while something
  /// needs real time (audio and video recording) or already sets the pace
  /// (rewind, turbo, the debugger).
  nonisolated func canFastForwardLoad(_ s: EmulationState, frameCount: Int) -> Bool {
    s.loopSettings.autoFastForward
      && frameCount < LoadFastForward.speed
      && !s.rewind.isActive
      && !videoRecorder.isRecordingFlag
      && !audioRecorder.isRecordingFlag
      && !(s.pc88.debugger?.isPaused ?? false)
  }

  /// One tick of the load fast forward: up to `LoadFastForward.speed` machine
  /// frames, ending early on the frame where the load ends.
  ///
  /// The frames are silent, so only the last `normalCount` of them (what this
  /// tick would have played) go to the ring buffer; the rest would pile up as
  /// latency. The frame that ends the load with a sound is that sound's first,
  /// and always goes out.
  nonisolated func runLoadFastForward(_ s: EmulationState, keeping normalCount: Int) {
    for index in 0..<LoadFastForward.speed {
      runHostFrame(s)
      let samples = s.pc88.takeAudioSamples()
      s.loadFastForward.noteAudio(samples.stereo)
      noteLoadFrames(s, count: 1)
      let ended = !s.loadFastForward.isActive
      if ended || index >= LoadFastForward.speed - normalCount {
        audio.drainSamples(samples, from: s.pc88)
      }
      if ended { return }
    }
  }

  /// Hand the audio generated since the last call to the output, and let the
  /// load detector hear it.
  nonisolated func drainAudio(_ s: EmulationState) {
    let samples = s.pc88.takeAudioSamples()
    audio.drainSamples(samples, from: s.pc88)
    if s.loopSettings.autoFastForward {
      s.loadFastForward.noteAudio(samples.stereo)
    }
  }

  /// Tell the load detector that machine frames ended.
  nonisolated func noteLoadFrames(_ s: EmulationState, count: Int) {
    // Taken even when the setting is off, so a stale access is not seen later.
    let diskRead = fddAccessed.exchange(false, ordering: .relaxed)
    let adpcmLoad = s.pc88.takeADPCMLoadActivity()
    guard s.loopSettings.autoFastForward else { return }
    s.loadFastForward.noteFrames(count, diskRead: diskRead, adpcmLoad: adpcmLoad)
  }

  /// Show the load detector the frame just rendered, and publish when a fast
  /// forward starts or stops.
  nonisolated func updateLoadFastForward(_ s: EmulationState) {
    if s.loopSettings.autoFastForward {
      s.loadFastForward.notePicture(s.render.pixels)
    }
    guard s.loadFastForward.takeActiveChange() else { return }
    let active = s.loadFastForward.isActive
    renderLog.debug("Load fast forward \(active ? "started" : "stopped")")
    // Ordered, unlike an unstructured `Task`: a stop must not overtake a start.
    DispatchQueue.main.async { [weak self] in
      self?.isFastForwardingLoad = active
    }
  }

  /// Slices per frame on the x1 path (`runFrameSliceForMetal`).
  nonisolated static let audioSlicesPerFrame = 4

  /// Run the next slice of the current frame, and render once it ends.
  ///
  /// Same queue contract as `runFrameForMetal`. The per-frame host work
  /// (input, paste, script) happens before slice 0, and the frame-end work
  /// after the slice that ends the frame, so both still sit on the frame
  /// boundary.
  nonisolated func runFrameSliceForMetal(_ s: EmulationState) {
    if s.render.sliceIndex == 0 {
      applyPendingInput(s)
      beginHostFrame(s)
    }
    let ended = s.pc88.runFrameSlice(s.render.sliceIndex, of: Self.audioSlicesPerFrame)
    drainAudio(s)
    guard ended else {
      s.render.sliceIndex += 1
      return
    }
    s.render.sliceIndex = 0
    endHostFrame(s)
    noteLoadFrames(s, count: 1)
    finishFrame(s)
  }

  /// Run one whole machine frame with the host's per-frame work around it.
  /// Under the emulation queue, like `runFrameForMetal`.
  nonisolated func runHostFrame(_ s: EmulationState) {
    beginHostFrame(s)
    // Finishes a frame the sliced path left part-way (switching to fast
    // forward mid-frame, or an AI agent running frames after a pause):
    // runFrame() stops at the same boundary.
    s.pc88.runFrame()
    s.render.sliceIndex = 0
    endHostFrame(s)
  }

  /// The host work that runs before each machine frame: paste, auto-boot,
  /// script playback and cheats.
  nonisolated func beginHostFrame(_ s: EmulationState) {
    tickPasteQueue(s)
    tickTapeAutoBoot(s)
    tickMemoryImageBoot(s)
    tickClickZonePlayer(s)
    tickScriptPlayer(s)
    applyCheats(s)
  }

  /// The host work that runs after each machine frame.
  nonisolated func endHostFrame(_ s: EmulationState) {
    // Advance the recording clock in lockstep with machine frames.
    if let r = s.script.recorder { r.frameIndex += 1 }
  }

  /// The frame-end half of a loop tick: debugger check, render, publish,
  /// rewind snapshot, recorders and the throttled UI updates.
  nonisolated func finishFrame(_ s: EmulationState) {
    // Breakpoint check: when the debugger halted the machine
    // mid-frame, tear the run loop down the same way the user
    // Pause button does. This ensures the cursor blink (which
    // uses wall-clock time, not T-states) also freezes.
    if let dbg = s.pc88.debugger, dbg.isPaused {
      Task { @MainActor [weak self] in
        self?.pause()
      }
    }

    // Skip the wall-clock cursor blink when the debugger has
    // pinned execution. Otherwise the 60Hz Metal loop would keep
    // toggling the cursor even as T-states stop advancing.
    let blink = !(s.pc88.debugger?.isPaused ?? false)
    renderCurrentFrame(s.pc88, into: &s.render.pixels, blinkCursor: blink,
                       debugTextLayerEnabled: s.loopSettings.debugTextLayerEnabled,
                       markTextPixels: s.loopSettings.markTextPixels)
    publishFrame(s)
    updateLoadFastForward(s)

    // Snapshot recording happens after render so the thumbnail
    // captured from the frame matches the state we just saved.
    recordRewindSnapshotIfNeeded(s)

    // Video recorder frame tap. Emulation speed is locked to x1 while recording,
    // so frameCount is always 1 here — one wall-clock frame = one file frame.
    if videoRecorder.isRecordingFlag {
      videoRecorder.appendFrame(s.render.pixels, width: 640, height: 400)
    }
    instantReplayRecorder.appendFrame(s.render.pixels, width: 640, height: 400)

    #if DEBUG
    dumpTextDMASnapshotIfRequested(s)

    #endif

    // SSG noise → haptic feedback detection
    let soundState = s.pc88.soundState
    gameController.detectSSGNoiseHaptic(sound: soundState,
                                        hapticEnabled: s.loopSettings.hapticEnabled)

    #if DEBUG
    // SSG noise state logging (for haptic feedback research)
    do {
      let snd = soundState
      let mixer = snd.ssgMixer
      let noiseA = (mixer & 0x08) == 0
      let noiseB = (mixer & 0x10) == 0
      let noiseC = (mixer & 0x20) == 0
      if noiseA || noiseB || noiseC {
        let volA = noiseA ? (snd.ssgVolume[0] & 0x1F) : 0
        let volB = noiseB ? (snd.ssgVolume[1] & 0x1F) : 0
        let volC = noiseC ? (snd.ssgVolume[2] & 0x1F) : 0
        let maxVol = max(volA, max(volB, volC))
        let envMode = (snd.ssgVolume[0] & 0x10) != 0 || (snd.ssgVolume[1] & 0x10) != 0 || (snd.ssgVolume[2] & 0x10) != 0
        renderLog.debug("[SSG] noise: A=\(noiseA ? "ON" : "  ") B=\(noiseB ? "ON" : "  ") C=\(noiseC ? "ON" : "  ") | period=\(snd.ssgNoisePeriod) | vol=\(volA)/\(volB)/\(volC) max=\(maxVol) | envShape=\(String(format:"%02X",snd.ssgEnvelopeShape)) envPeriod=\(snd.ssgEnvelopePeriod) envMode=\(envMode)")
      }
    }
    #endif

    // Update disk access indicators (throttled to ~4Hz to reduce SwiftUI overhead)
    if s.render.countUITick() {
      let diskActivity = s.pc88.takeDiskActivity()
      let d0 = diskActivity[0]
      let d1 = diskActivity[1]
      let cd = s.pc88.takeCDActivity()
      let tapeProgressSample = s.pc88.tapeProgress
      // Sampled here, on the thread that owns the deck, for the same reason
      // progress is: the UI must never read `machine.cassette` itself. A
      // rewind can swap the mounted tape out from under the UI, and this is
      // what notices.
      let tapeMountedSample = s.pc88.isTapeLoaded

      // Capture an OCR snapshot if a feature reads the screen (piggyback on 4Hz
      // UI update). `ScreenReader` is main-actor state, so the *decision*
      // is made on the main thread one tick earlier and left here as an
      // atomic request; only the pixel copy happens on the emulation thread.
      let ocrFrame: OCRFrame? =
        ocrSampleRequested.exchange(false, ordering: .relaxed)
          ? s.render.captureOCRFrame(text: s.pc88.copyTextAsUnicode()) : nil

      // `DispatchQueue.main.async`, not `Task { @MainActor }`: this fires from
      // the emulation thread several times a second and the hops must land in
      // the order they were made. Unstructured `Task`s carry no such ordering.
      DispatchQueue.main.async { [weak self] in
        guard let self else { return }
        self.drive0Access = d0
        self.drive1Access = d1
        if self.cdAccess != cd { self.cdAccess = cd }
        // Written only on change: an Observable property notifies on every
        // set, and a stopped tape would otherwise invalidate views at 4Hz.
        if self.tapeProgress != tapeProgressSample { self.tapeProgress = tapeProgressSample }
        if self.isTapeMounted != tapeMountedSample { self.isTapeMounted = tapeMountedSample }

        // Refresh the loop's snapshot of main-actor UI settings. The display
        // ones also have immediate hooks; this covers the rest (haptics) and
        // acts as a backstop.
        self.syncLoopSettings()

        if let ocrFrame { self.screenReader.sample(ocrFrame) }
        if self.screenReader.wantsSample {
          self.ocrSampleRequested.store(true, ordering: .relaxed)
        }
        self.followPrompts()
      }
    }
  }

  /// Hand the just-rendered frame (`RenderState.pixels`) to the renderer,
  /// together with the display metadata needed to interpret them.
  ///
  /// `is400LineMode` travels with the frame because the Metal view can no
  /// longer read it off the live bus: that is emulation-thread state, and it
  /// could have changed since this frame was drawn.
  /// - Parameter counted: false for a frame rendered on the main thread while
  ///   the loop is parked, so it does not inflate the FPS readout.
  nonisolated func publishFrame(_ s: EmulationState, counted: Bool = true) {
    framePublisher.publish(pixels: s.render.pixels,
                           is400LineMode: s.pc88.is400LineMode,
                           counted: counted)
  }

  // MARK: - Screen Rendering

  /// Draw the machine's current state and publish it, for when the loop is
  /// not drawing: after a reset or a load, or when a display setting changes
  /// while paused.
  ///
  /// Takes the queue. Even with the loop stopped, a debugger window or an AI
  /// tool may be using the machine, and the frame is drawn only there.
  func renderScreen() {
    let textLayer = debugTextLayerEnabled
    whileStopped { s in
      renderCurrentFrame(s.pc88, into: &s.render.pixels, blinkCursor: false, debugTextLayerEnabled: textLayer)
      publishFrame(s, counted: false)

      #if DEBUG
      dumpTextDMASnapshotIfRequested(s)
      #endif
    }
  }

  // MARK: - Screenshot

  private nonisolated static func imageData(from image: CGImage, format: String) -> Data? {
    let bitmap = NSBitmapImageRep(cgImage: image)
    switch format {
    case "jpeg":
      return bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.9])
    case "heic":
      let data = NSMutableData()
      guard let dest = CGImageDestinationCreateWithData(data, "public.heic" as CFString, 1, nil) else { return nil }
      CGImageDestinationAddImage(dest, image, nil)
      guard CGImageDestinationFinalize(dest) else { return nil }
      return data as Data
    default:
      return bitmap.representation(using: .png, properties: [:])
    }
  }

  /// Save a screenshot, either to the preset directory (auto-save mode)
  /// or via NSSavePanel (ask-every-time mode). Controlled by
  /// `Settings.screenshotAutoSave`.
  func saveScreenshot() {
    let format = Settings.shared.screenshotFormat
    let ext = format == "jpeg" ? "jpg" : format

    let formatter = DateFormatter.stable(pattern: "yyyyMMdd-HHmmss")
    let defaultName = "Bubilator88-\(formatter.string(from: .now)).\(ext)"

    let url: URL
    if Settings.shared.screenshotAutoSave {
      let dir = Settings.shared.screenshotDirectory
        ?? NSHomeDirectory() + "/Pictures"
      let dirURL = URL(filePath: dir, directoryHint: .isDirectory)
      try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)
      url = dirURL.appending(component: defaultName)
    } else {
      let panel = NSSavePanel()
      panel.title = String(localized: "Save Screenshot", comment: "")
      panel.nameFieldStringValue = defaultName
      switch format {
      case "jpeg": panel.allowedContentTypes = [.jpeg]
      case "heic": panel.allowedContentTypes = [.heic]
      default:     panel.allowedContentTypes = [.png]
      }
      panel.canCreateDirectories = true
      guard panel.runModal() == .OK, let chosen = panel.url else { return }
      url = chosen
    }

    guard let data = renderScreenshotData(format: format) else {
      showAlert(
        title: String(localized: "Screenshot Error", comment: ""),
        message: String(localized: "Screenshot failed", comment: "")
      )
      return
    }

    do {
      try data.write(to: url, options: .atomic)
      if Settings.shared.screenshotAutoSave {
        showToast(String(localized: "Screenshot saved", comment: ""))
      }
    } catch {
      showAlert(
        title: String(localized: "Screenshot Error", comment: ""),
        message: error.localizedDescription
      )
    }
  }

  /// Copy the current screen to the system clipboard as a PNG image.
  func copyScreenshotToClipboard() {
    guard let data = renderScreenshotData(format: "png") else {
      showAlert(
        title: String(localized: "Screenshot Error", comment: ""),
        message: String(localized: "Screenshot failed", comment: "")
      )
      return
    }
    let pb = NSPasteboard.general
    pb.clearContents()
    pb.setData(data, forType: .png)
    showToast(String(localized: "Screenshot copied to clipboard", comment: ""))
  }

  /// The screen as PNG, filtered as displayed. Used by the Siri screen export.
  func screenImageData() -> Data? {
    renderScreenshotData(format: "png")
  }

  private func renderScreenshotData(format: String) -> Data? {
    // Prefer the Metal filter pipeline — matches what's on screen
    // (CRT phosphor, Enhanced/xBRZ, AI Upscaler, scanlines, etc.).
    if let cgImage = metalView?.captureFilteredImage() {
      return Self.imageData(from: cgImage, format: format)
    }
    // Fallback: raw unfiltered 640×400 (Metal unavailable)
    var buffer = Array(repeating: UInt8(0), count: PC88.frameBufferSize)
    // Reached on the main thread from a menu command, so the render has to take
    // the emulation queue — it reads GVRAM and text VRAM while the emulation thread is
    // writing them (`THREADING.md` §2).
    let debugTextLayer = debugTextLayerEnabled
    emu.sync { s in
      renderCurrentFrame(s.pc88, into: &buffer, blinkCursor: false,
                         debugTextLayerEnabled: debugTextLayer)
    }
    return createCGImage(from: buffer).flatMap { Self.imageData(from: $0, format: format) }
  }

  nonisolated func createCGImage(from pixelBuffer: [UInt8]) -> CGImage? {
    let width = PC88.frameWidth
    let height = PC88.frameHeight
    let bytesPerRow = width * 4
    let colorSpace = CGColorSpaceCreateDeviceRGB()

    return pixelBuffer.withUnsafeBytes { rawBuffer -> CGImage? in
      guard let data = CFDataCreate(nil, rawBuffer.baseAddress!.assumingMemoryBound(to: UInt8.self), rawBuffer.count),
            let provider = CGDataProvider(data: data) else { return nil }
      return CGImage(
        width: width,
        height: height,
        bitsPerComponent: 8,
        bitsPerPixel: 32,
        bytesPerRow: bytesPerRow,
        space: colorSpace,
        bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
        provider: provider,
        decode: nil,
        shouldInterpolate: false,
        intent: .defaultIntent
      )
    }
  }

  // MARK: - Memory Dump

  /// Show a save panel and write a full memory dump (main RAM, GVRAM planes,
  /// tvram, sub-CPU RAM, ext RAM if installed) into the selected directory.
  /// The user types a directory name in the save panel; Bubilator88 creates
  /// it and fills it with the cross-emulator dump layout defined in
  /// docs/MEMORY_DUMP_FORMAT.md.
  func dumpMemoryViaSavePanel() {
    let panel = NSSavePanel()
    panel.title = String(localized: "Dump Memory…", comment: "Develop menu memory dump title")
    let stamp = ISO8601DateFormatter().string(from: .now)
      .replacingOccurrences(of: ":", with: "-")
    panel.nameFieldStringValue = "Bubilator88-memdump-\(stamp)"
    panel.canCreateDirectories = true
    let response = panel.runModal()
    guard response == .OK, let url = panel.url else { return }
    let metadata = [
      "boot_mode": bootMode.rawValue,
      "disk0": drive0FileName ?? "-",
      "disk1": drive1FileName ?? "-",
    ]
    do {
      let files = try emu.sync { s in
        try MemoryDump.write(pc88: s.pc88, to: url, metadata: metadata)
      }
      // (dump success confirmation not shown)
      _ = files
    } catch {
      showAlert(
        title: String(localized: "Dump Error", comment: ""),
        message: error.localizedDescription
      )
    }
  }

  #if DEBUG
  // MARK: - Debug Text DMA Snapshot

  func dumpTextDMASnapshotToDefaultPath() {
    let report = emu.sync { $0.pc88.textDMADebugSnapshot().debugReport() }
    let payload = """
    trigger: menu
    \(report)
    """

    do {
      try payload.write(toFile: textDMASnapshotDumpPath, atomically: true, encoding: .utf8)
      showToast("Text DMA snapshot: \(textDMASnapshotDumpPath)")
    } catch {
      showAlert(
        title: String(localized: "Snapshot Error", comment: ""),
        message: error.localizedDescription
      )
    }
  }

  nonisolated func dumpTextDMASnapshotIfRequested(_ s: EmulationState) {
    var triggerReason: String?
    if textDMASnapshotAutoDumpRequested, !s.render.textDMASnapshotAutoDumped {
      s.render.textDMASnapshotAutoDumped = true
      triggerReason = "startup"
    } else if FileManager.default.fileExists(atPath: textDMASnapshotTriggerPath) {
      triggerReason = "trigger"
      try? FileManager.default.removeItem(atPath: textDMASnapshotTriggerPath)
    }
    guard let triggerReason else { return }

    let report = s.pc88.textDMADebugSnapshot().debugReport()
    let payload = """
    trigger: \(triggerReason)
    \(report)
    """
    do {
      try payload.write(toFile: textDMASnapshotDumpPath, atomically: true, encoding: .utf8)
      renderLog.debug("TEXT DMA: snapshot written to \(textDMASnapshotDumpPath) [\(triggerReason)]")
    } catch {
      renderLog.error("TEXT DMA: failed to write snapshot to \(textDMASnapshotDumpPath): \(error)")
    }
  }
  #endif
}
