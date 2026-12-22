import Testing
@_spi(Debug) import Bubilator88Core
@testable import Bubilator88

/// The mutating calls stay outside `#expect`: the macro cannot take them.
struct LoadFastForwardTests {
  /// Feeds the detector one loop tick at a time, the way the emulation loop
  /// does: one machine frame normally, `speed` frames while it is active.
  private struct Feed {
    var detector = LoadFastForward()
    var picture = [UInt8](repeating: 0, count: 640 * 400 * 4)
    var frame = 0

    mutating func change(pixels: Int) {
      for i in 0..<pixels { picture[i * 4] &+= 1 }
    }

    /// Runs `frames` machine frames. `changedPixels` and `sound` are asked
    /// once per machine frame. Returns how many frames ran fast. Silence is a
    /// constant level, not zero: a chip can rest away from it.
    @discardableResult
    mutating func run(
      _ frames: Int, diskEvery: Int? = 20, adpcm: Bool = false,
      changedPixels: (Int) -> Int = { _ in 0 }, sound: (Int) -> Bool = { _ in false }
    ) -> Int {
      var fast = 0
      let end = frame + frames
      while frame < end {
        let batch = detector.isActive ? LoadFastForward.speed : 1
        for _ in 0..<batch {
          frame += 1
          if batch > 1 { fast += 1 }
          let changed = changedPixels(frame)
          if changed > 0 { change(pixels: changed) }
          detector.noteAudio(sound(frame) ? [0, 0, 0.1, 0.1] : [0.5, 0.5, 0.5, 0.5])
          detector.noteFrames(1, diskRead: diskEvery.map { frame % $0 == 0 } ?? false,
                              adpcmLoad: adpcm)
          if batch > 1, !detector.isActive { break }
        }
        detector.notePicture(picture)
      }
      return fast
    }
  }

  @Test func silentStillLoadIsSkipped() {
    var feed = Feed()
    let early = feed.run(LoadFastForward.quietFrames)
    #expect(early == 0)
    let fast = feed.run(600)
    #expect(fast > 500)
  }

  @Test func nothingHappensWithoutTheDisk() {
    var feed = Feed()
    let fast = feed.run(600, diskEvery: nil)
    #expect(fast == 0)
  }

  /// A single read, as an autosave or a drive check makes.
  @Test func oneReadIsNotALoad() {
    var feed = Feed()
    let fast = feed.run(170, diskEvery: 100)
    #expect(fast == 0)
  }

  /// A dozen sectors in a row and then nothing, as a small save makes. The
  /// disk is long done when the picture has been still for a second.
  @Test func shortBurstIsNotALoad() {
    var feed = Feed()
    feed.run(120, diskEvery: nil)
    let burst = feed.run(12, diskEvery: 1)
    let after = feed.run(300, diskEvery: nil)
    #expect(burst + after == 0)
  }

  /// Streaming from disk while music or speech plays.
  @Test func soundKeepsNormalSpeed() {
    var feed = Feed()
    let fast = feed.run(600, adpcm: true, sound: { _ in true })
    #expect(fast == 0)
  }

  @Test func movingPictureKeepsNormalSpeed() {
    var feed = Feed()
    let fast = feed.run(600, changedPixels: { $0 % 2 == 0 ? 4000 : 0 })
    #expect(fast == 0)
  }

  @Test func soundStopsItWithinTheSameFrame() {
    var feed = Feed()
    feed.run(200)
    #expect(feed.detector.isActive)
    feed.detector.noteAudio([0, 0, 0.1, 0.1])
    feed.detector.noteFrames(1, diskRead: true, adpcmLoad: false)
    #expect(!feed.detector.isActive)
  }

  @Test func pictureChangeStopsIt() {
    var feed = Feed()
    feed.run(200)
    #expect(feed.detector.isActive)
    feed.change(pixels: 1)
    feed.detector.notePicture(feed.picture)
    #expect(!feed.detector.isActive)
  }

  @Test func diskFallingSilentStopsIt() {
    var feed = Feed()
    feed.run(200)
    #expect(feed.detector.isActive)
    feed.run(LoadFastForward.diskGapFrames + LoadFastForward.speed, diskEvery: nil)
    #expect(!feed.detector.isActive)
  }

  @Test func inputStopsItForAWhile() {
    var feed = Feed()
    feed.run(200)
    #expect(feed.detector.isActive)
    feed.detector.noteInput()
    #expect(!feed.detector.isActive)
    let soon = feed.run(LoadFastForward.quietFrames - 1)
    #expect(soon == 0)
    let later = feed.run(100)
    #expect(later > 0)
  }

  /// Onryo Senki blinks a small sign, about twice a second, while it loads
  /// its samples.
  @Test func blinkingSignIsIgnoredWhileSamplesLoad() {
    let blink: (Int) -> Int = { $0 % 28 == 0 ? 328 : 0 }
    var samples = Feed()
    let withSamples = samples.run(900, adpcm: true, changedPixels: blink)
    #expect(withSamples > 700)

    var plain = Feed()
    let without = plain.run(900, changedPixels: blink)
    #expect(without == 0)
  }

  @Test func typedTextIsMovementEvenWhileSamplesLoad() {
    var feed = Feed()
    feed.run(200, adpcm: true)
    #expect(feed.detector.isActive)
    let start = feed.frame
    feed.run(120, adpcm: true, changedPixels: { _ in 40 })
    #expect(!feed.detector.isActive)
    #expect(feed.frame - start >= 120)

    var slow = Feed()
    slow.run(200, adpcm: true, changedPixels: { $0 % 7 == 0 ? 40 : 0 })
    #expect(!slow.detector.isActive)
  }

  @Test func activeChangeIsReportedOnceAndSurvivesAReset() {
    var feed = Feed()
    feed.run(200)
    let started = feed.detector.takeActiveChange()
    let again = feed.detector.takeActiveChange()
    #expect(started)
    #expect(!again)
    feed.detector.reset()
    #expect(!feed.detector.isActive)
    let stopped = feed.detector.takeActiveChange()
    #expect(stopped)
  }
}

/// The loop side: what one tick runs once the detector has decided. Drives
/// `runTick` directly, so nothing depends on the wall clock or on ROM files; a
/// machine without ROMs shows a still picture and makes no sound.
@MainActor
struct LoadFastForwardLoopTests {
  /// Runs `ticks` loop ticks with the disk busy. Returns the T-states each took.
  ///
  /// Off the main actor, as in the app: the suites run together, and some of
  /// the others time what happens on it.
  private func run(
    _ vm: EmulatorViewModel, ticks: Int, frameCount: Int = 1, enabled: Bool = true
  ) async -> [UInt64] {
    let emu = vm.emu
    return await Task.detached {
      emu.sync { s in
        s.loopSettings.autoFastForward = enabled
        return (0..<ticks).map { _ in
          s.pc88.onFDDEvent?(0, .access)
          let before = s.pc88.totalTStates
          vm.runTick(s, frameCount: frameCount)
          return s.pc88.totalTStates - before
        }
      }
    }.value
  }

  /// Ticks at x1 that outlast `quietFrames`.
  private let settle = (LoadFastForward.quietFrames + 10) * EmulatorViewModel.audioSlicesPerFrame

  @Test func loadRunsEightFramesPerTick() async {
    let vm = EmulatorViewModel()
    let start = await run(vm, ticks: EmulatorViewModel.audioSlicesPerFrame)
    let frame = start.reduce(0, +)
    let ticks = await run(vm, ticks: settle)
    let last = Double(ticks.last ?? 0) / Double(frame)
    #expect(abs(last - Double(LoadFastForward.speed)) < 0.1)
  }

  @Test func settingOffKeepsEveryTickToOneSlice() async {
    let vm = EmulatorViewModel()
    let frame = await run(vm, ticks: EmulatorViewModel.audioSlicesPerFrame, enabled: false).reduce(0, +)
    let ticks = await run(vm, ticks: settle, enabled: false)
    #expect(ticks.allSatisfy { $0 < frame })
  }

  @Test func keyPressDropsBackToOneFrame() async {
    let vm = EmulatorViewModel()
    let frame = await run(vm, ticks: EmulatorViewModel.audioSlicesPerFrame).reduce(0, +)
    _ = await run(vm, ticks: settle)
    let wasActive = vm.emu.sync { $0.loadFastForward.isActive }
    #expect(wasActive)
    vm.inputQueue.post(.releaseAllKeys)
    let tick = await run(vm, ticks: 1)
    #expect(Double(tick[0]) < Double(frame) * 1.1)
  }

  /// Turbo and the speeds from x8 up already run at least this fast.
  @Test func turboIsNotChanged() async {
    let vm = EmulatorViewModel()
    _ = await run(vm, ticks: 15, frameCount: LoadFastForward.speed)
    let active = vm.emu.sync { $0.loadFastForward.isActive }
    #expect(!active)
  }
}
