import SwiftUI
// `TranslationSession` is a non-Sendable class whose `translate(_:)` is a plain
// nonisolated async method, so calling it from this @MainActor type counts as
// sending the session across isolation domains. The session is only ever
// created and used from the main actor (Apple's own usage pattern), so the
// diagnostics are downgraded rather than worked around.
@preconcurrency import Translation

/// Sequence numbers are assigned on the emulation queue, before delivery.
nonisolated struct OCRFrame: Sendable {
  let sequence: UInt64
  let pixels: [UInt8]
}

/// Compare against the last successful OCR input, just like AI upscaling.
/// A pause or explicit request can outlive the last periodic UI tick.
nonisolated struct OCRSchedule {
  private var lastSequence: UInt64 = 0
  private var completed: [UInt8]?
  private var active: [UInt8]?
  private var pending: (pixels: [UInt8], immediate: Bool)?
  private var started: ContinuousClock.Instant?
  private var notBefore: ContinuousClock.Instant?

  var isBusy: Bool { started != nil }

  mutating func observe(_ frame: OCRFrame, immediate: Bool = false) {
    guard frame.sequence > lastSequence else { return }
    lastSequence = frame.sequence
    guard !isBusy || immediate else { return }
    pending = (frame.pixels, immediate)
  }

  mutating func start(at now: ContinuousClock.Instant) -> [UInt8]? {
    guard !isBusy, let pending else { return nil }
    self.pending = nil
    if !pending.immediate, let notBefore, now < notBefore { return nil }
    let pixels = pending.pixels
    if let completed, completed.count == pixels.count, completed.withUnsafeBytes({ previous in
      pixels.withUnsafeBytes { current in
        pixels.isEmpty || memcmp(previous.baseAddress!, current.baseAddress!, pixels.count) == 0
      }
    }) { return nil }
    started = now
    active = pixels
    return pixels
  }

  /// Leave the worker occupied until the old Vision call returns.
  mutating func reset() {
    completed = nil
    active = nil
    pending = nil
    notBefore = nil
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

/// Orchestrates Vision OCR text detection and translation overlay.
///
/// Pipeline: `ScreenTextRecognizer` (Vision OCR) → Translation.framework
///
/// Two-state model:
/// - `isSessionActive`: translation pipeline running (session + background OCR)
/// - `isOverlayVisible`: overlay shown to user (toggled rapidly without teardown)
@Observable @MainActor
final class TranslationManager {

  // MARK: - Public State

  /// Whether the translation session is active and OCR runs in background.
  var isSessionActive: Bool = false

  /// Whether the translation overlay is visible to the user.
  var isOverlayVisible: Bool = false

  /// Convenience for external code. Reads overlay visibility.
  var isEnabled: Bool { isOverlayVisible }

  /// OCR detection rectangles with optional translation text.
  var ocrDetectionRects: [OCRDetectionRect] = []

  // MARK: - Internal State

  private var translationConfiguration: TranslationSession.Configuration?
  private var translationCache: [String: String] = [:]
  @ObservationIgnored private var schedule = OCRSchedule()
  @ObservationIgnored private var generation = 0
  private var cropCache = ScreenTextRecognizer.CropCache()
  @ObservationIgnored private var translator: (@MainActor (String) async throws -> String)?
  @ObservationIgnored private(set) var translationRetry: Task<Void, Never>?

  // MARK: - Translation Session

  /// SwiftUI translation configuration binding for `.translationTask` modifier.
  var configuration: TranslationSession.Configuration? {
    get { translationConfiguration }
    set { translationConfiguration = newValue }
  }

  /// Called once when TranslationSession becomes available via `.translationTask`.
  func setSession(_ session: TranslationSession) {
    installTranslator { text in
      try await session.translate(text).targetText
    }
  }

  /// The first recognition may finish before the translation session is ready.
  func installTranslator(_ translate: @escaping @MainActor (String) async throws -> String) {
    translator = translate
    guard ocrDetectionRects.contains(where: { $0.needsTranslation }) else { return }
    translationRetry?.cancel()
    let job = generation
    translationRetry = Task {
      await translateAndPublish(ocrDetectionRects, job: job)
    }
  }

  // MARK: - Show / Hide

  /// Show overlay. Results appear instantly from cache/last OCR.
  func show() {
    isOverlayVisible = true
  }

  /// Hide overlay without destroying session or cache.
  func hide() {
    isOverlayVisible = false
  }

  // MARK: - Process Frame (Vision OCR)

  var wantsOCRSample: Bool { isSessionActive && !schedule.isBusy }

  func sampleOCR(_ frame: OCRFrame, immediate: Bool = false) {
    guard isSessionActive, frame.pixels.count == 640 * 400 * 4 else { return }
    schedule.observe(frame, immediate: immediate)
    startIfReady()
  }

  private func startIfReady() {
    guard isSessionActive, let pixels = schedule.start(at: .now) else { return }
    let job = generation
    Task {
      let success = await processOCR(pixels, job: job)
      schedule.finish(at: .now, success: success)
      // Pausing stops the UI ticks. Deliver an urgent sample even in that case.
      startIfReady()
    }
  }

  private func processOCR(_ pixelBuffer: [UInt8], job: Int) async -> Bool {
    guard job == generation else { return false }
    let legacy = UserDefaults.standard.bool(forKey: "LegacyTranslationOCR")
    let lines = await Task.detached(priority: .userInitiated) { [cropCache] () -> [ScreenTextLine]? in
      if !legacy,
         let lines = await ScreenTextRecognizer.translationLines(pixelBuffer, cache: cropCache) {
        return lines
      }
      return await ScreenTextRecognizer.recognize(pixelBuffer: pixelBuffer, width: 640, height: 400)
    }.value
    guard job == generation, let lines else { return false }
    let rects = lines.map { line in
      OCRDetectionRect(
        rect: line.rect,
        text: line.text,
        isJapanese: line.text.unicodeScalars.contains(where: { Self.isJapanese($0) }))
    }

    await publishOCR(rects)
    return true
  }

  /// Change the retry target only once OCR has produced a replacement.
  func publishOCR(_ rects: [OCRDetectionRect]) async {
    generation += 1
    translationRetry?.cancel()
    translationRetry = nil
    await translateAndPublish(rects, job: generation)
  }

  /// A reset or a newer recognition invalidates pending translation work.
  private func translateAndPublish(_ rects: [OCRDetectionRect], job: Int, delay: Duration = .seconds(1)) async {
    guard generation == job, !Task.isCancelled else { return }
    var allRects = rects
    for i in allRects.indices where allRects[i].needsTranslation {
      let text = allRects[i].text
      if let cached = translationCache[text] {
        allRects[i].translatedText = cached
      } else if let translator {
        let translated = try? await translator(Self.katakanaToHiragana(text))
        guard generation == job, !Task.isCancelled else { return }
        guard let translated else { continue }
        if translationCache.count >= 500 { translationCache.removeAll() }
        translationCache[text] = translated
        allRects[i].translatedText = translated
      }
    }

    ocrDetectionRects = allRects
    translationRetry = nil
    guard translator != nil, allRects.contains(where: { $0.needsTranslation }) else { return }
    // Retry failed lines even while the machine is paused. Back off on
    // persistent errors, and never retain the manager during the wait.
    translationRetry = Task { [weak self] in
      do { try await Task.sleep(for: delay) } catch { return }
      guard let self, generation == job else { return }
      await translateAndPublish(ocrDetectionRects, job: job, delay: min(delay * 2, .seconds(30)))
    }
  }

  // MARK: - Hard Reset

  /// Full teardown for emulator reset or language change.
  func hardReset() {
    translationRetry?.cancel()
    translationRetry = nil
    translator = nil
    isSessionActive = false
    isOverlayVisible = false
    translationConfiguration = nil
    translationCache = [:]
    cropCache = ScreenTextRecognizer.CropCache()
    generation += 1
    schedule.reset()
    ocrDetectionRects = []
  }

  // MARK: - Prepare Translation

  /// Trigger translation session creation. Call when isSessionActive becomes true.
  func prepareTranslation() {
    let targetLang = Settings.shared.translationTargetLanguage
    translationConfiguration = .init(
      source: Locale.Language(identifier: "ja"),
      target: Locale.Language(identifier: targetLang)
    )
  }

  // MARK: - Private Helpers

  /// Convert katakana (full-width and half-width) to hiragana for better translation.
  /// PC-8801 games use katakana-only text; translation engines treat katakana as
  /// loanwords and just romanize them. Hiragana triggers proper Japanese translation.
  private nonisolated static func katakanaToHiragana(_ text: String) -> String {
    var result = text

    // Half-width katakana → full-width katakana (via CFStringTransform)
    let mutable = NSMutableString(string: result)
    CFStringTransform(mutable, nil, kCFStringTransformFullwidthHalfwidth, true)
    result = mutable as String

    // Full-width katakana (U+30A1-30F6) → hiragana (U+3041-3096)
    var output = ""
    for scalar in result.unicodeScalars {
      if (0x30A1...0x30F6).contains(scalar.value) {
        output.unicodeScalars.append(Unicode.Scalar(scalar.value - 0x60)!)
      } else {
        output.unicodeScalars.append(scalar)
      }
    }
    return output
  }

  /// Check if a Unicode scalar is Japanese (hiragana, katakana, CJK, or half-width katakana).
  private nonisolated static func isJapanese(_ scalar: Unicode.Scalar) -> Bool {
    switch scalar.value {
    case 0x3040...0x309F: return true  // Hiragana
    case 0x30A0...0x30FF: return true  // Katakana
    case 0x4E00...0x9FFF: return true  // CJK Unified Ideographs
    case 0xFF61...0xFF9F: return true  // Half-width Katakana
    case 0x3000...0x303F: return true  // CJK Symbols & Punctuation
    default: return false
    }
  }
}

// MARK: - Data Types

/// OCR detection rectangle with optional translation.
struct OCRDetectionRect: Identifiable {
  let id = UUID()
  let rect: CGRect       // normalized 0..1, top-left origin
  let text: String       // detected text
  let isJapanese: Bool   // contains Japanese characters
  var translatedText: String?  // translation result (nil if not yet translated)

  var needsTranslation: Bool { isJapanese && text.count >= 2 && translatedText == nil }
}
