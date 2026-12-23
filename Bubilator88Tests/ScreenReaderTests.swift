import CoreGraphics
import Foundation
import Testing
@testable import Bubilator88

/// Stands in for Vision: each call waits until the test releases it.
private actor FakeVision {
  private(set) var calls = 0
  private(set) var running = 0
  private(set) var mostRunning = 0
  private var waiting: [CheckedContinuation<[ScreenTextLine]?, Never>] = []

  func read() async -> [ScreenTextLine]? {
    calls += 1
    running += 1
    mostRunning = max(mostRunning, running)
    let lines = await withCheckedContinuation { waiting.append($0) }
    running -= 1
    return lines
  }

  func release(_ lines: [ScreenTextLine]?) {
    waiting.removeFirst().resume(returning: lines)
  }

  func waitForCall(_ n: Int) async {
    while calls < n || waiting.isEmpty { await Task.yield() }
  }
}

@MainActor
struct ScreenReaderTests {
  private let vision = FakeVision()
  private let reader: ScreenReader
  private let manager: TranslationManager

  init() {
    let vision = vision
    reader = ScreenReader { _, _ in await vision.read() }
    manager = TranslationManager(reader: reader)
  }

  private static let look = CGRect(x: 0.1, y: 0.1, width: 0.2, height: 0.05)
  private static let talk = CGRect(x: 0.1, y: 0.5, width: 0.2, height: 0.05)

  /// A frame with one shade under each of the two lines.
  private func screen(look: UInt8 = 1, talk: UInt8 = 1, elsewhere: UInt8 = 0) -> [UInt8] {
    var pixels = [UInt8](repeating: 0, count: 640 * 400 * 4)
    pixels[(45 * 640 + 100) * 4] = look
    pixels[(205 * 640 + 100) * 4] = talk
    pixels[(350 * 640 + 600) * 4] = elsewhere
    return pixels
  }

  private var lines: [ScreenTextLine] {
    [ScreenTextLine(text: "見る", rect: Self.look), ScreenTextLine(text: "話す", rect: Self.talk)]
  }

  /// Runs one OCR to completion.
  private func read(_ sequence: UInt64, _ pixels: [UInt8], call: Int) async {
    reader.sample(OCRFrame(sequence: sequence, pixels: pixels), immediate: true)
    await vision.waitForCall(call)
    await vision.release(lines)
    while reader.latest?.pixels != pixels { await Task.yield() }
    while !manager.ocrDetectionRects.allSatisfy({ $0.translatedText != nil }) { await Task.yield() }
  }

  private func showAndHide() async {
    manager.installTranslator { "translated " + $0 }
    manager.show(over: OCRFrame(sequence: 1, pixels: screen()))
    await read(1, screen(), call: 1)
    #expect(manager.ocrDetectionRects.map(\.translatedText) == ["translated 見る", "translated 話す"])
    manager.hide()
  }

  @Test func nothingIsReadWithoutAClient() async {
    #expect(!reader.wantsSample)
    reader.sample(OCRFrame(sequence: 1, pixels: screen()), immediate: true)
    manager.show(over: OCRFrame(sequence: 1, pixels: screen()))
    #expect(reader.wantsSample)
    manager.hide()
    #expect(!reader.wantsSample)
    reader.sample(OCRFrame(sequence: 2, pixels: screen()), immediate: true)
    for _ in 0..<100 { await Task.yield() }
    #expect(await vision.calls == 0)
  }

  @Test func oneOCRAtATimeEvenWhenShownAgain() async {
    manager.show(over: OCRFrame(sequence: 1, pixels: screen()))
    reader.sample(OCRFrame(sequence: 1, pixels: screen()), immediate: true)
    await vision.waitForCall(1)
    manager.hide()
    manager.show(over: OCRFrame(sequence: 1, pixels: screen(look: 2)))
    reader.sample(OCRFrame(sequence: 2, pixels: screen(look: 2)), immediate: true)
    for _ in 0..<100 { await Task.yield() }
    #expect(await vision.calls == 1)
    await vision.release(lines)
    await vision.waitForCall(2)
    await vision.release(lines)
    while reader.latest?.pixels != screen(look: 2) { await Task.yield() }
    #expect(await vision.mostRunning == 1)
  }

  @Test func hidingKeepsTheReadingThatWasRunning() async {
    manager.show(over: OCRFrame(sequence: 1, pixels: screen()))
    reader.sample(OCRFrame(sequence: 1, pixels: screen()), immediate: true)
    await vision.waitForCall(1)
    manager.hide()
    var requests: [String] = []
    manager.installTranslator { requests.append($0); return $0 }
    await vision.release(lines)
    while reader.latest == nil { await Task.yield() }
    for _ in 0..<100 { await Task.yield() }
    #expect(requests.isEmpty)
    manager.show(over: OCRFrame(sequence: 1, pixels: screen()))
    #expect(manager.ocrDetectionRects.map(\.text) == ["見る", "話す"])
    await manager.translationRetry?.value
    #expect(requests == ["見る", "話す"])
  }

  @Test func showingTheSameScreenAgainNeedsNoOCR() async {
    await showAndHide()
    manager.show(over: OCRFrame(sequence: 1, pixels: screen()))
    #expect(manager.ocrDetectionRects.map(\.translatedText) == ["translated 見る", "translated 話す"])
    reader.sample(OCRFrame(sequence: 2, pixels: screen()), immediate: true)
    for _ in 0..<100 { await Task.yield() }
    #expect(await vision.calls == 1)
  }

  @Test func onlyUnchangedLinesComeBackAtOnce() async {
    await showAndHide()
    manager.show(over: OCRFrame(sequence: 1, pixels: screen(talk: 9, elsewhere: 9)))
    #expect(manager.ocrDetectionRects.map(\.translatedText) == ["translated 見る"])
    manager.hide()
    manager.show(over: OCRFrame(sequence: 1, pixels: screen(look: 9, talk: 9)))
    #expect(manager.ocrDetectionRects.isEmpty)
  }

  @Test func readingFromBeforeShowingAgainIsNotDrawnOverANewScene() async {
    manager.installTranslator { "translated " + $0 }
    manager.show(over: OCRFrame(sequence: 1, pixels: screen()))
    reader.sample(OCRFrame(sequence: 1, pixels: screen()), immediate: true)
    await vision.waitForCall(1)
    manager.hide()
    let next = OCRFrame(sequence: 2, pixels: screen(look: 9, talk: 9))
    manager.show(over: next)
    reader.sample(next, immediate: true)
    await vision.release(lines)
    // The new scene is read next, so the old reading has been dealt with.
    await vision.waitForCall(2)
    #expect(manager.ocrDetectionRects.isEmpty)
    await vision.release([ScreenTextLine(text: "歩く", rect: Self.look)])
    while manager.ocrDetectionRects.first?.translatedText == nil { await Task.yield() }
    #expect(manager.ocrDetectionRects.map(\.text) == ["歩く"])
  }

  @Test func readingFromBeforeShowingAgainServesTheSameScreen() async {
    manager.installTranslator { "translated " + $0 }
    manager.show(over: OCRFrame(sequence: 1, pixels: screen()))
    reader.sample(OCRFrame(sequence: 1, pixels: screen()), immediate: true)
    await vision.waitForCall(1)
    manager.hide()
    manager.show(over: OCRFrame(sequence: 2, pixels: screen()))
    reader.sample(OCRFrame(sequence: 2, pixels: screen()), immediate: true)
    await vision.release(lines)
    while manager.ocrDetectionRects.count < 2 { await Task.yield() }
    #expect(manager.ocrDetectionRects.map(\.text) == ["見る", "話す"])
    #expect(await vision.calls == 1)
  }

  @Test func sessionArrivingWhileHiddenTranslatesNothing() async {
    manager.show(over: OCRFrame(sequence: 1, pixels: screen()))
    await manager.publishOCR([OCRDetectionRect(rect: Self.look, text: "見る", isJapanese: true)])
    manager.hide()
    var requests: [String] = []
    manager.installTranslator { requests.append($0); return $0 }
    #expect(manager.translationRetry == nil)
    for _ in 0..<100 { await Task.yield() }
    #expect(requests.isEmpty)
  }

  @Test func hidingStopsTranslationRetries() async throws {
    manager.show(over: OCRFrame(sequence: 1, pixels: screen()))
    manager.installTranslator { _ in throw CancellationError() }
    await manager.publishOCR([OCRDetectionRect(rect: Self.look, text: "見る", isJapanese: true)])
    let retry = try #require(manager.translationRetry)
    manager.hide()
    #expect(retry.isCancelled)
    #expect(manager.translationRetry == nil)
  }

  @Test func twoClientsShareOneOCR() async {
    var prompts: [[String]] = []
    // Far longer than the test can take on a busy machine.
    reader.start(.prompts, every: .seconds(3600)) { prompts.append($0.lines.map(\.text)) }
    manager.show(over: OCRFrame(sequence: 1, pixels: screen()))
    reader.sample(OCRFrame(sequence: 1, pixels: screen()), immediate: true)
    await vision.waitForCall(1)
    await vision.release(lines)
    while manager.ocrDetectionRects.isEmpty { await Task.yield() }
    #expect(prompts == [["見る", "話す"]])
    #expect(await vision.calls == 1)
    // Hiding the overlay leaves the slower client in charge.
    manager.hide()
    #expect(!reader.wantsSample)
  }

  @Test func resetForgetsTheScreen() async {
    await showAndHide()
    manager.hardReset()
    #expect(reader.latest == nil)
    manager.show(over: OCRFrame(sequence: 1, pixels: screen()))
    #expect(manager.ocrDetectionRects.isEmpty)
  }

  /// Text written while the text display is off changes no pixel.
  @Test func newTextOnTheSamePictureIsReadAgain() {
    var schedule = OCRSchedule()
    let t = ContinuousClock.now
    for (sequence, text, isRead) in [(1, "", true), (2, "", false), (3, "V2 MODE ONLY !", true)] as [(UInt64, String, Bool)] {
      schedule.observe(OCRFrame(sequence: sequence, pixels: screen(), text: text), immediate: true)
      #expect((schedule.start(at: t) != nil) == isRead)
      schedule.finish(at: t, success: true)
    }
  }

  @Test func intervalHoldsBackOnlyPeriodicFrames() {
    var schedule = OCRSchedule()
    let t = ContinuousClock.now
    let gap = Duration.seconds(2)
    #expect(schedule.isDue(at: t, interval: gap))
    schedule.observe(OCRFrame(sequence: 1, pixels: [1]))
    #expect(schedule.start(at: t, interval: gap) == [1])
    schedule.finish(at: t + .milliseconds(200), success: true)
    #expect(!schedule.isDue(at: t + .seconds(1), interval: gap))
    schedule.observe(OCRFrame(sequence: 2, pixels: [2]))
    #expect(schedule.start(at: t + .seconds(1), interval: gap) == nil)
    // A client with a shorter interval joins.
    schedule.observe(OCRFrame(sequence: 3, pixels: [3]))
    #expect(schedule.start(at: t + .seconds(1), interval: .zero) == [3])
    schedule.finish(at: t + .milliseconds(1200), success: true)
    schedule.observe(OCRFrame(sequence: 4, pixels: [4]), immediate: true)
    #expect(schedule.start(at: t + .milliseconds(1300), interval: gap) == [4])
  }
}
