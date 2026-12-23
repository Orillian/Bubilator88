import CoreGraphics
import Foundation

/// Sequence numbers are assigned on the emulation queue, before delivery.
nonisolated struct OCRFrame: Sendable {
  let sequence: UInt64
  let pixels: [UInt8]
  /// Text VRAM at the same moment, from `PC88.copyTextAsUnicode()`.
  var text = ""
}

/// Compare against the last successful OCR input, just like AI upscaling.
/// A pause or explicit request can outlive the last periodic UI tick.
nonisolated struct OCRSchedule {
  private var lastSequence: UInt64 = 0
  private var completed: OCRFrame?
  /// The frame being read, from `start` to `finish`.
  private(set) var active: OCRFrame?
  private var pending: (frame: OCRFrame, immediate: Bool)?
  private var started: ContinuousClock.Instant?
  private var lastStart: ContinuousClock.Instant?
  private var notBefore: ContinuousClock.Instant?

  var isBusy: Bool { started != nil }

  /// Whether `interval` has passed since the last OCR began.
  func isDue(at now: ContinuousClock.Instant, interval: Duration) -> Bool {
    lastStart.map { now >= $0 + interval } ?? true
  }

  mutating func observe(_ frame: OCRFrame, immediate: Bool = false) {
    guard frame.sequence > lastSequence else { return }
    lastSequence = frame.sequence
    guard !isBusy || immediate else { return }
    pending = (frame, immediate)
  }

  mutating func start(at now: ContinuousClock.Instant, interval: Duration = .zero) -> [UInt8]? {
    guard !isBusy, let pending else { return nil }
    self.pending = nil
    if !pending.immediate {
      guard isDue(at: now, interval: interval) else { return nil }
      if let notBefore, now < notBefore { return nil }
    }
    let pixels = pending.frame.pixels
    // The text counts too: a program can write it with the display off.
    let last = completed?.text == pending.frame.text ? completed?.pixels : nil
    if let last, last.count == pixels.count, last.withUnsafeBytes({ previous in
      pixels.withUnsafeBytes { current in
        pixels.isEmpty || memcmp(previous.baseAddress!, current.baseAddress!, pixels.count) == 0
      }
    }) { return nil }
    started = now
    lastStart = now
    active = pending.frame
    return pixels
  }

  mutating func dropPending() {
    pending = nil
  }

  /// Leave the worker occupied until the old Vision call returns.
  mutating func reset() {
    completed = nil
    active = nil
    pending = nil
    notBefore = nil
    lastStart = nil
  }

  mutating func finish(at now: ContinuousClock.Instant, success: Bool) {
    guard let started else { return }
    self.started = nil
    guard let active else { return }
    self.active = nil
    if success { completed = active }
    notBefore = now + (now - started)
  }
}

/// One recognized screen. `pixels` is the frame the boxes belong to.
nonisolated struct ScreenReading: Sendable {
  /// Which frame was read, as numbered by `OCRFrame`.
  let sequence: UInt64
  let pixels: [UInt8]
  /// `OCRFrame.text`: exact, but text screen only, and not always displayed.
  let text: String
  let lines: [ScreenTextLine]

  /// This reading with a newer frame, less the lines that have changed.
  func updated(to frame: OCRFrame) -> ScreenReading {
    ScreenReading(sequence: frame.sequence, pixels: frame.pixels, text: frame.text,
                  lines: lines.filter { isUnchanged($0.rect, in: frame.pixels) })
  }

  /// Whether the pixels under a normalized box are the same in `other`.
  func isUnchanged(_ rect: CGRect, in other: [UInt8]) -> Bool {
    let width = 640
    let height = 400
    guard pixels.count == width * height * 4, other.count == pixels.count else { return false }
    let box = rect.applying(CGAffineTransform(scaleX: CGFloat(width), y: CGFloat(height))).integral
      .intersection(CGRect(x: 0, y: 0, width: width, height: height))
    guard !box.isEmpty else { return false }
    let count = Int(box.width) * 4
    return pixels.withUnsafeBytes { old in
      other.withUnsafeBytes { new in
        (Int(box.minY)..<Int(box.maxY)).allSatisfy { y in
          let start = (y * width + Int(box.minX)) * 4
          return memcmp(old.baseAddress! + start, new.baseAddress! + start, count) == 0
        }
      }
    }
  }
}

/// The only place that runs OCR on the live screen. Every feature that needs
/// the text registers here and gets the same reading, so turning on a second
/// one never starts a second OCR.
///
/// The shortest interval among the registered clients sets the pace. With no
/// client nothing is sampled.
@MainActor
final class ScreenReader {
  /// In the order they receive a reading.
  enum Client: Int {
    case prompts
    case translation
  }

  typealias Recognizer = @Sendable ([UInt8], ScreenTextRecognizer.CropCache) async -> [ScreenTextLine]?
  typealias Handler = @MainActor (ScreenReading) async -> Void

  /// The last successful reading. Kept while no client is registered, so a
  /// returning one has something to start from.
  private(set) var latest: ScreenReading?

  private var clients: [Client: (interval: Duration, handler: Handler)] = [:]
  private var schedule = OCRSchedule()
  private var cropCache = ScreenTextRecognizer.CropCache()
  private var generation = 0
  private let recognize: Recognizer

  init(recognize: @escaping Recognizer = ScreenReader.vision) {
    self.recognize = recognize
  }

  /// Whether the emulation loop should hand over a frame at its next UI tick.
  var wantsSample: Bool {
    guard let interval, !schedule.isBusy else { return false }
    return schedule.isDue(at: .now, interval: interval)
  }

  private var interval: Duration? { clients.values.map(\.interval).min() }

  /// Registers `client`. An interval of zero reads as often as the pause after
  /// each OCR allows. The handler's own work counts towards that pause.
  /// The first reading can be of a frame older than this call, when its OCR was
  /// already running. Without a handler, look at `latest`.
  func start(_ client: Client, every interval: Duration = .zero, handler: @escaping Handler = { _ in }) {
    clients[client] = (interval, handler)
  }

  /// An OCR already running still completes and becomes `latest`.
  func stop(_ client: Client) {
    clients[client] = nil
    if clients.isEmpty { schedule.dropPending() }
  }

  func sample(_ frame: OCRFrame, immediate: Bool = false) {
    guard !clients.isEmpty, frame.pixels.count == 640 * 400 * 4 else { return }
    schedule.observe(frame, immediate: immediate)
    startIfReady()
  }

  /// Forgets the screen, for a machine reset. The clients stay registered.
  func reset() {
    generation += 1
    schedule.reset()
    cropCache = ScreenTextRecognizer.CropCache()
    latest = nil
  }

  private func startIfReady() {
    guard let interval, schedule.start(at: .now, interval: interval) != nil,
          let frame = schedule.active else { return }
    let job = generation
    Task {
      let success = await read(frame, job: job)
      schedule.finish(at: .now, success: success)
      // Pausing stops the UI ticks. Deliver an urgent sample even in that case.
      startIfReady()
    }
  }

  private func read(_ frame: OCRFrame, job: Int) async -> Bool {
    let lines = await Task.detached(priority: .userInitiated) { [recognize, cropCache] in
      await recognize(frame.pixels, cropCache)
    }.value
    guard job == generation, let lines else { return false }
    let reading = ScreenReading(sequence: frame.sequence, pixels: frame.pixels, text: frame.text, lines: lines)
    latest = reading
    for client in clients.keys.sorted(by: { $0.rawValue < $1.rawValue }) {
      // A handler can suspend, and the user can turn the next one off.
      guard job == generation else { return false }
      await clients[client]?.handler(reading)
    }
    return true
  }

  private nonisolated static func vision(_ pixels: [UInt8], cache: ScreenTextRecognizer.CropCache) async -> [ScreenTextLine]? {
    let legacy = UserDefaults.standard.bool(forKey: "LegacyTranslationOCR")
    if !legacy, let lines = await ScreenTextRecognizer.translationLines(pixels, cache: cache) {
      return lines
    }
    return await ScreenTextRecognizer.recognize(pixelBuffer: pixels, width: 640, height: 400)
  }
}
