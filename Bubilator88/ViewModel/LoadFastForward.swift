import Foundation

/// Decides when the machine is only loading, so the emulation loop can skip
/// ahead at turbo speed and drop back to normal by itself.
///
/// Loading means the disk is being read while nothing happens for the player:
/// no sound, and a picture that stands still. All three have to hold for
/// `quietFrames`, and any one of them ending stops the fast forward. A game
/// that streams from disk while it sings or animates is therefore left alone.
///
/// One case is looser. While a game copies samples into the ADPCM RAM, a small
/// change now and then (a blinking "loading" sign) does not count as movement.
/// Text being typed out does: it changes the picture too often.
///
/// Counts are in machine frames, so the decision does not depend on how fast
/// they run. Lives in `EmulationState` and is touched only by the emulation
/// loop, apart from `reset()`.
nonisolated struct LoadFastForward {
  /// Machine frames per loop tick while active, the same as turbo.
  static let speed = 8

  /// How long the picture, the sound and the input must be quiet: 1 second.
  static let quietFrames = 60
  /// Longest pause between disk reads within one load. Games decompress or
  /// move what they read in between.
  static let diskGapFrames = 90
  /// How long the disk must have been read, from the first read of the load to
  /// the latest, before a fast forward starts. An autosave or a drive check is
  /// over sooner, however many sectors it takes.
  static let minimumLoadFrames = 45

  /// Peak-to-peak level above which a frame has sound. Below it lies the
  /// rounding noise of a chip that is keyed off.
  static let audibleLevel: Float = 0.002

  /// Pause between ADPCM RAM writes that still belongs to one load.
  static let adpcmGapFrames = 60
  /// Largest change (pixels of 640×400) that a loading sign makes.
  static let smallChangePixels = 1000
  /// Small changes allowed within `changeWindowFrames`.
  static let maximumSmallChanges = 12
  static let changeWindowFrames = 120
  /// This many changed pictures in a row are movement, whatever their size.
  /// At `speed` the picture is compared only once per 8 frames, so counting
  /// changes alone would take too long to notice text being typed.
  static let movementRun = 3

  private(set) var isActive = false

  private var frame = 0
  /// First and latest read of the current load.
  private var loadStart = 0
  private var lastDisk: Int?
  private var lastADPCM: Int?
  private var lastSound = 0
  private var lastInput = 0
  private var lastMovement = 0
  private var smallChanges: [Int] = []
  private var changeRun = 0
  private var pendingSound = false

  /// The last picture compared, valid only while `hasPrevious`.
  private var previous: [UInt8] = []
  private var hasPrevious = false

  private var publishedActive = false

  /// Forget everything seen so far. Call when the machine's timeline is
  /// replaced (a reset, a state load, a disk change).
  mutating func reset() {
    let published = publishedActive
    self = LoadFastForward()
    publishedActive = published
  }

  /// The user pressed a key or moved the mouse.
  mutating func noteInput() {
    lastInput = frame
    isActive = false
  }

  /// Audio the machine produced, in pieces of any size, before the
  /// `noteFrames` call that ends the frame it belongs to.
  mutating func noteAudio(_ stereo: [Float]) {
    guard !pendingSound, let first = stereo.first else { return }
    var low = first, high = first
    for sample in stereo {
      low = min(low, sample)
      high = max(high, sample)
    }
    pendingSound = high - low > Self.audibleLevel
  }

  /// `count` machine frames ended. Stops a fast forward as soon as there is
  /// sound or the disk falls silent; starting one waits for `notePicture`.
  mutating func noteFrames(_ count: Int, diskRead: Bool, adpcmLoad: Bool) {
    frame += count
    if diskRead {
      if !isDiskBusy { loadStart = frame }
      lastDisk = frame
    }
    if adpcmLoad { lastADPCM = frame }
    if pendingSound { lastSound = frame }
    pendingSound = false
    if !isLoadingQuietly { isActive = false }
  }

  /// The picture after the latest frame, compared with the one before it.
  ///
  /// Skipped, and taken as movement, while the disk is idle: then the answer
  /// cannot matter, and normal play does not pay for the comparison.
  mutating func notePicture(_ pixels: [UInt8]) {
    guard isDiskBusy else {
      hasPrevious = false
      lastMovement = frame
      isActive = false
      return
    }
    noteChange(pixels: changedPixels(in: pixels))
    isActive = isLoadingQuietly
      && frame - lastMovement >= Self.quietFrames
      && frame - lastInput >= Self.quietFrames
      && (lastDisk ?? 0) - loadStart >= Self.minimumLoadFrames
  }

  /// Whether `isActive` differs from what this last returned true for, so the
  /// loop tells the main thread only about changes.
  mutating func takeActiveChange() -> Bool {
    guard isActive != publishedActive else { return false }
    publishedActive = isActive
    return true
  }

  // MARK: - Conditions

  private var isDiskBusy: Bool {
    lastDisk.map { frame - $0 < Self.diskGapFrames } ?? false
  }

  private var isLoadingQuietly: Bool {
    isDiskBusy && frame - lastSound >= Self.quietFrames
  }

  private mutating func noteChange(pixels: Int) {
    smallChanges.removeAll { frame - $0 >= Self.changeWindowFrames }
    guard pixels > 0 else {
      changeRun = 0
      return
    }
    changeRun += 1
    smallChanges.append(frame)
    let loadingSamples = lastADPCM.map { frame - $0 < Self.adpcmGapFrames } ?? false
    let isLoadingSign = loadingSamples
      && pixels <= Self.smallChangePixels
      && changeRun < Self.movementRun
      && smallChanges.count <= Self.maximumSmallChanges
    if !isLoadingSign { lastMovement = frame }
  }

  /// Pixels that differ from the previous picture, counted only until it is
  /// clear that the change is not small. The first picture counts as changed.
  private mutating func changedPixels(in pixels: [UInt8]) -> Int {
    if previous.count != pixels.count {
      previous = [UInt8](repeating: 0, count: pixels.count)
      hasPrevious = false
    }
    let comparable = hasPrevious
    hasPrevious = true
    return pixels.withUnsafeBytes { new in
      previous.withUnsafeMutableBytes { old in
        guard let from = new.baseAddress, let to = old.baseAddress else { return 0 }
        if comparable, memcmp(from, to, new.count) == 0 { return 0 }
        var changed = comparable ? 0 : Int.max
        if comparable {
          let a = new.bindMemory(to: UInt32.self)
          let b = old.bindMemory(to: UInt32.self)
          for i in 0..<a.count where a[i] != b[i] {
            changed += 1
            if changed > Self.smallChangePixels { break }
          }
        }
        memcpy(to, from, new.count)
        return changed
      }
    }
  }
}
