import SwiftUI
// `TranslationSession` is a non-Sendable class whose `translate(_:)` is a plain
// nonisolated async method, so calling it from this @MainActor type counts as
// sending the session across isolation domains. The session is only ever
// created and used from the main actor (Apple's own usage pattern), so the
// diagnostics are downgraded rather than worked around.
@preconcurrency import Translation

/// Translates the text `ScreenReader` finds and publishes it for the overlay.
///
/// Two-state model:
/// - `isSessionActive`: the translation session and the cached translations
///   exist, so showing the overlay again needs no setup
/// - `isOverlayVisible`: overlay shown; only then does this read or translate
@Observable @MainActor
final class TranslationManager {

  // MARK: - Public State

  /// Whether the translation session exists. It outlives hiding the overlay.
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
  @ObservationIgnored private let reader: ScreenReader
  @ObservationIgnored private var generation = 0
  @ObservationIgnored private var translator: (@MainActor (String) async throws -> String)?
  @ObservationIgnored private(set) var translationRetry: Task<Void, Never>?

  init(reader: ScreenReader = ScreenReader()) {
    self.reader = reader
  }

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
    translateMissing()
  }

  private func translateMissing() {
    guard isOverlayVisible, translator != nil, ocrDetectionRects.contains(where: { $0.needsTranslation }) else { return }
    translationRetry?.cancel()
    let job = generation
    translationRetry = Task {
      await translateAndPublish(ocrDetectionRects, job: job)
    }
  }

  // MARK: - Show / Hide

  /// Shows the overlay over `frame`, the screen as it is now. Lines of the
  /// last reading whose pixels have not changed appear at once; the rest wait
  /// for the next OCR, so an old translation never covers a new scene.
  func show(over frame: OCRFrame) {
    guard !isOverlayVisible else { return }
    isOverlayVisible = true
    generation += 1
    let known = ocrDetectionRects
    ocrDetectionRects = reader.latest.map { last in
      Self.detections(last.lines.filter { last.isUnchanged($0.rect, in: frame.pixels) })
    } ?? []
    for i in ocrDetectionRects.indices where ocrDetectionRects[i].needsTranslation {
      let text = ocrDetectionRects[i].text
      ocrDetectionRects[i].translatedText = translationCache[text]
        ?? known.first { $0.text == text }?.translatedText
    }
    reader.start(.translation) { [weak self] reading in
      // An OCR from before this call may still be running. Its lines belong
      // here only if the screen has not changed since.
      guard reading.sequence >= frame.sequence || reading.pixels == frame.pixels else { return }
      await self?.publishOCR(Self.detections(reading.lines))
    }
    translateMissing()
  }

  /// Hides the overlay and stops reading and translating. The session, the
  /// translations and the reader's last screen stay for the next `show`.
  func hide() {
    isOverlayVisible = false
    reader.stop(.translation)
    generation += 1
    translationRetry?.cancel()
    translationRetry = nil
  }

  private static func detections(_ lines: [ScreenTextLine]) -> [OCRDetectionRect] {
    lines.map { line in
      OCRDetectionRect(
        rect: line.rect,
        text: line.text,
        isJapanese: line.text.unicodeScalars.contains(where: { isJapanese($0) }))
    }
  }

  // MARK: - Translate a Reading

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

  /// The machine was reset, or a state loaded. A visible overlay stays on.
  func forgetScreen() {
    generation += 1
    translationRetry?.cancel()
    translationRetry = nil
    ocrDetectionRects = []
    reader.reset()
  }

  // MARK: - Hard Reset

  /// Full teardown for emulator reset or language change.
  func hardReset() {
    hide()
    reader.reset()
    translator = nil
    isSessionActive = false
    translationConfiguration = nil
    translationCache = [:]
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
