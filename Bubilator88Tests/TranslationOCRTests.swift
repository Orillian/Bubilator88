import CoreGraphics
import Testing
@testable import Bubilator88

struct TranslationOCRTests {
  @MainActor @Test func lateTranslationSessionUsesLatestRecognition() async throws {
    let manager = TranslationManager()
    manager.show(over: OCRFrame(sequence: 1, pixels: []))
    await manager.publishOCR([OCRDetectionRect(rect: .zero, text: "見る", isJapanese: true)])
    await manager.publishOCR([OCRDetectionRect(rect: .zero, text: "話す", isJapanese: true)])
    #expect(manager.translationRetry == nil)
    var requests: [String] = []
    manager.installTranslator { text in
      requests.append(text)
      return "Talk"
    }
    let translation = try #require(manager.translationRetry)
    await translation.value
    #expect(requests == ["話す"])
    #expect(manager.ocrDetectionRects.first?.translatedText == "Talk")
  }

  @Test func blinkingCursorDoesNotInvalidateCompletedWork() {
    var schedule = OCRSchedule()
    let t = ContinuousClock.now
    // Cursor flips every 540 ms. Both samples of the other phase can
    // arrive during a 575 ms recognition that began on the second tick.
    schedule.observe(OCRFrame(sequence: 1, pixels: [1, 0]))
    #expect(schedule.start(at: t) == [1, 0])
    for tick in 1...2 {
      schedule.observe(OCRFrame(sequence: UInt64(tick + 1), pixels: [1, 1]))
      #expect(schedule.start(at: t + .milliseconds(270 * tick)) == nil)
    }
    schedule.finish(at: t + .milliseconds(575), success: true)
    schedule.observe(OCRFrame(sequence: 4, pixels: [1, 0]))
    #expect(schedule.start(at: t + .milliseconds(1150)) == nil)
    schedule.observe(OCRFrame(sequence: 5, pixels: [2, 0]))
    #expect(schedule.start(at: t + .milliseconds(1350)) == [2, 0])
  }

  @MainActor @Test func retriesOnlyMissingTranslationsWithoutAnotherFrame() async throws {
    let manager = TranslationManager()
    var requests: [String] = []
    manager.installTranslator { text in
      requests.append(text)
      if requests.count == 2 { throw CancellationError() }
      return "translated " + text
    }
    let rects = ["見る", "聞く"].map { OCRDetectionRect(rect: .zero, text: $0, isJapanese: true) }
    await manager.publishOCR(rects)
    #expect(manager.ocrDetectionRects.map(\.translatedText) == ["translated 見る", nil])
    let retry = try #require(manager.translationRetry)
    await retry.value
    #expect(requests == ["見る", "聞く", "聞く"])
    #expect(manager.ocrDetectionRects.map(\.translatedText) == ["translated 見る", "translated 聞く"])
    #expect(manager.translationRetry == nil)
  }

  @MainActor @Test func newRecognitionAndResetCancelTranslationRetries() async throws {
    let manager = TranslationManager()
    manager.installTranslator { _ in throw CancellationError() }
    let rects = [OCRDetectionRect(rect: .zero, text: "調べる", isJapanese: true)]
    await manager.publishOCR(rects)
    let first = try #require(manager.translationRetry)
    await manager.publishOCR([])
    #expect(first.isCancelled)
    #expect(manager.ocrDetectionRects.isEmpty)
    await manager.publishOCR(rects)
    let second = try #require(manager.translationRetry)
    manager.hardReset()
    #expect(second.isCancelled)
    #expect(manager.translationRetry == nil)
  }

  @Test func onlySuccessfulIdenticalFramesAreSkipped() {
    var schedule = OCRSchedule()
    let t = ContinuousClock.now
    let a: [UInt8] = [0, 2, 3, 255]
    let b: [UInt8] = [0, 2, 3, 254]
    schedule.observe(OCRFrame(sequence: 1, pixels: a))
    #expect(schedule.start(at: t) == a)
    schedule.finish(at: t + .seconds(1), success: true)
    schedule.observe(OCRFrame(sequence: 2, pixels: a), immediate: true)
    #expect(schedule.start(at: t + .seconds(2)) == nil)
    schedule.observe(OCRFrame(sequence: 3, pixels: b))
    #expect(schedule.start(at: t + .seconds(2)) == b)
    schedule.finish(at: t + .seconds(3), success: false)
    schedule.observe(OCRFrame(sequence: 4, pixels: b))
    #expect(schedule.start(at: t + .seconds(4)) == b)
  }

  @Test func slowWorkerRestsForItsRuntimeAndUsesFreshPixels() {
    var schedule = OCRSchedule()
    let t = ContinuousClock.now
    schedule.observe(OCRFrame(sequence: 1, pixels: [1]))
    #expect(schedule.start(at: t) == [1])
    schedule.observe(OCRFrame(sequence: 2, pixels: [2]))
    #expect(schedule.start(at: t + .seconds(1)) == nil)
    schedule.finish(at: t + .seconds(2), success: true)
    schedule.observe(OCRFrame(sequence: 3, pixels: [3]))
    #expect(schedule.start(at: t + .seconds(3)) == nil)
    schedule.observe(OCRFrame(sequence: 4, pixels: [4]))
    #expect(schedule.start(at: t + .seconds(4)) == [4])
  }

  @Test func olderTickCannotReplacePausedFrame() {
    var schedule = OCRSchedule()
    let t = ContinuousClock.now
    schedule.observe(OCRFrame(sequence: 1, pixels: [1]))
    #expect(schedule.start(at: t) == [1])
    schedule.observe(OCRFrame(sequence: 3, pixels: [3]), immediate: true)
    schedule.observe(OCRFrame(sequence: 2, pixels: [1]))
    #expect(schedule.start(at: t) == nil)
    schedule.finish(at: t + .seconds(1), success: true)
    #expect(schedule.start(at: t + .seconds(1)) == [3])
    schedule.finish(at: t + .seconds(2), success: true)
    schedule.observe(OCRFrame(sequence: 2, pixels: [1]))
    #expect(schedule.start(at: t + .seconds(4)) == nil)
  }

  @Test func resetWaitsForOldWorkerAndInvalidatesPreviousOutput() {
    var schedule = OCRSchedule()
    let t = ContinuousClock.now
    schedule.observe(OCRFrame(sequence: 1, pixels: [1]))
    #expect(schedule.start(at: t) == [1])
    schedule.reset()
    schedule.observe(OCRFrame(sequence: 2, pixels: [1]), immediate: true)
    #expect(schedule.start(at: t + .seconds(1)) == nil)
    schedule.finish(at: t + .seconds(2), success: true)
    #expect(schedule.start(at: t + .seconds(2)) == [1])
  }

  @Test func reusesOnlyIdenticalInputsAndEvictsOldCrops() async {
    let cache = ScreenTextRecognizer.CropCache(byteLimit: 16)
    let pixels = [UInt8](repeating: 255, count: 16)
    let crop = ScreenTextRecognizer.Crop(pixels: pixels, width: 2)
    let wide = ScreenTextRecognizer.Crop(pixels: pixels, width: 4)
    var changed = pixels
    changed[12] = 0
    let other = ScreenTextRecognizer.Crop(pixels: changed, width: 2)
    let lines = [ScreenTextLine(text: "選択", rect: CGRect(x: 0, y: 0, width: 1, height: 1),
                                readings: [.init(text: "選択", confidence: 0.5)])]
    #expect(await cache.scan(crop) { _ in nil } == nil)
    #expect(await cache.scan(crop) { _ in lines } == lines)
    #expect(await cache.scan(crop) { _ in nil } == lines)
    #expect(await cache.scan(wide) { _ in nil } == nil)
    #expect(await cache.scan(other) { _ in [] } == [])
    #expect(await cache.scan(crop) { _ in nil } == nil)
  }

  @Test func restoresCropCoordinatesAndPreservesEmptyRows() {
    let wide = ScreenTextRecognizer.Crop(pixels: Array(repeating: 0, count: 64 * 16 * 4), width: 64)
    let narrow = ScreenTextRecognizer.Crop(pixels: Array(repeating: 0, count: 32 * 32 * 4), width: 32)
    let text = ScreenTextLine(text: "選択", rect: CGRect(x: 0.125, y: 0.625, width: 0.25, height: 0.25),
                              readings: [.init(text: "選択", confidence: 0.5)])
    let margin = ScreenTextLine(text: "余白", rect: CGRect(x: 0.75, y: 0.625, width: 0.25, height: 0.25))
    let rows = ScreenTextRecognizer.splitSheet([text, margin], crops: [wide, wide, narrow], width: 64, height: 64)
    let expected = ScreenTextLine(text: text.text, rect: CGRect(x: 0.25, y: 0.25, width: 0.5, height: 0.5),
                                  readings: text.readings)
    #expect(rows == [[], [], [expected]])
  }

  @Test func reusesConfidentLabelsOnlyWhenComplete() {
    let box = CGRect(x: 128, y: 352, width: 96, height: 16)
    func accepts(_ text: String, confidence: Float = 1, menu: Bool = false) -> Bool {
      let line = ScreenTextLine(text: text, rect: CGRect(x: 0.2, y: 0.88, width: 0.15, height: 0.04),
                                readings: [.init(text: text, confidence: confidence)])
      return ScreenTextRecognizer.canReuseLabel(line, in: box, menu: menu)
    }
    #expect(accepts("ひょんな事から"))
    #expect(accepts("取調室に行く", menu: true))
    #expect(!accepts("１取調室に行く", menu: true))
    #expect(!accepts("「こんにちは"))
    #expect(!accepts("取調室に行く", confidence: 0.5))
    #expect(!accepts("聞く", menu: true))
  }

  @Test func onlyTrustCompleteDialogueWithMatchingBounds() {
    let box = CGRect(x: 128, y: 352, width: 96, height: 16)
    var line = ScreenTextLine(text: "「こんにちは」", rect: CGRect(x: 0.2, y: 0.88, width: 0.15, height: 0.04))
    line.readings = [.init(text: line.text, confidence: 1)]
    #expect(ScreenTextRecognizer.canReuseLabel(line, in: box, menu: false))
    #expect(!ScreenTextRecognizer.canReuseLabel(line, in: box.insetBy(dx: -12, dy: 0), menu: false))
    line.readings = [.init(text: line.text, confidence: 0.5)]
    #expect(!ScreenTextRecognizer.canReuseLabel(line, in: box, menu: false))
  }

  @Test func repeatedIsolatedDotsDoNotFormMenuRows() {
    var pixels = [UInt8](repeating: 0, count: 640 * 400 * 4)
    for y in 0..<400 {
      for x in 32..<64 { pixels[(y * 640 + x) * 4 + 1] = 255 }
    }
    for top in [66, 98, 130] {
      for (row, columns) in [[18, 28], [3, 4], [12], [22, 23], [7, 8]].enumerated() {
        for x in columns {
          for y in (top + row * 2)..<(top + row * 2 + 2) {
            pixels[(y * 640 + 32 + x) * 4] = 255
          }
        }
      }
    }
    #expect(ScreenTextRecognizer.labelRegions(pixels).isEmpty)
  }

  @Test func findsNarrowOffGridMenu() {
    var pixels = [UInt8](repeating: 0, count: 640 * 400 * 4)
    // A dark 47-pixel panel between two textured borders.
    for y in 0..<400 {
      for x in [38, 86] { pixels[(y * 640 + x) * 4] = UInt8(y % 2 + 1) }
    }
    for top in [25, 42, 59] {
      for y in top..<(top + 13) {
        for x in 43..<82 where x % 4 == 3 || x == 81 { pixels[(y * 640 + x) * 4 + 2] = 109 }
      }
    }
    let bands = ScreenTextRecognizer.labelRegions(pixels)
    #expect(bands.count == 3)
    #expect(bands.allSatisfy { $0.rect.minX <= 43 && $0.rect.maxX >= 81 &&
        $0.rect.minX >= 39 && $0.rect.maxX <= 86 })
  }

  @Test func projectsInkAcrossIrregularBackgrounds() throws {
    var pixels = [UInt8](repeating: 0, count: 640 * 400 * 4)
    for y in 40..<124 {
      for x in 20..<250 {
        let i = (640 * y + x) * 4
        pixels[i] = UInt8((x + y) % 7)
        if (69..<90).contains(y) && (49..<173).contains(x) && x % 4 == 1 {
          pixels[i] = 0
          pixels[i + 1] = 77
        }
      }
    }
    let seed = CGRect(x: 58, y: 68, width: 101, height: 24)
    let region = try #require(ScreenTextRecognizer.projectInk(pixels, seed: seed))
    #expect(region.rect == CGRect(x: 49, y: 69, width: 121, height: 21))
    #expect(region.color == 77 << 8)
    #expect(ScreenTextRecognizer.projectInk(pixels, seed: CGRect(x: 0, y: 0, width: 28, height: 18)) == nil)
  }

  @Test func candidatesUseIndependentReads() {
    typealias Reading = ScreenTextLine.Reading
    let first = Reading(text: "女だった。", confidence: 0.5)
    let second = Reading(text: "王女だった。", confidence: 0.5)
    let high = Reading(text: "玉女だった。", confidence: 1)
    #expect(ScreenTextRecognizer.selectReading([[first, second], [second], [high]]) == second.text)
    #expect(ScreenTextRecognizer.selectReading([[first], [second, second, second]]) == first.text)
    let numeric = Reading(text: "1女だった。", confidence: 1)
    #expect(ScreenTextRecognizer.selectReading([[first], [numeric], [numeric]]) == first.text)
    #expect(ScreenTextRecognizer.selectReading([[high], [second]]) == high.text)
    #expect(ScreenTextRecognizer.selectReading([[first], [high]]) == high.text)
    #expect(ScreenTextRecognizer.selectReading([[second], [first], [first]]) == second.text)
  }

  @Test func findsTouchingRowsWithoutEmptySeparators() {
    var pixels = [UInt8](repeating: 0, count: 640 * 400 * 4)
    for y in 316..<400 {
      let count = (y - 316) % 28 < 2 ? 8 : 110
      for x in 0..<count { pixels[(y * 640 + x * 3) * 4] = 255 }
    }
    let box = CGRect(x: 0, y: 0.75, width: 0.7, height: 0.2)
    let bands = ScreenTextRecognizer.touchingRows(pixels, around: box)
    #expect(bands.map(\.minY) == [316, 344, 372])
    #expect(bands.last?.maxY == 400)
    #expect(ScreenTextRecognizer.touchingRows(pixels, around: CGRect(x: 0, y: 0.8, width: 1, height: 0.08)).isEmpty)
    for y in 316..<400 {
      for x in 0..<110 { pixels[(y * 640 + x * 3) * 4] = 255 }
    }
    #expect(ScreenTextRecognizer.touchingRows(pixels, around: box).isEmpty)
  }

  @Test func splitsNonSequentialHorizontalMenu() {
    func line(_ x: Int, _ w: Int, _ text: String) -> ScreenTextLine {
      ScreenTextLine(text: text, rect: CGRect(x: CGFloat(x) / 640, y: 0.6,
                                              width: CGFloat(w) / 640, height: 0.05))
    }
    let full = [line(0, 112, "8きた6"), line(117, 299, "ひがし 2みなみ 4にし")]
    let labels = [line(32, 32, "きた"), line(144, 64, "ひがし"),
                  line(272, 48, "みなみ"), line(384, 32, "にし")]
    #expect(ScreenTextRecognizer.mergeLabels(full, labels) == labels)
    #expect(ScreenTextRecognizer.mergeLabels(full, [labels[0]]) == full)
    let body = line(32, 176, "ちめいでいどう")
    #expect(ScreenTextRecognizer.mergeLabels([line(0, 208, "5ちめいで、いどう")], [body]) == [body])
  }

  @Test func compactsOnlyDoubledMenuGlyphs() {
    let width = 48
    var pixels = [UInt8](repeating: 0, count: width * 16 * 4)
    for y in 0..<16 {
      for x in [2, 3, 34, 35] {
        pixels[(y * width + x) * 4] = 255
      }
    }
    let compact = ScreenTextRecognizer.compactMenu(pixels, width: width, height: 16)
    let expectedBytes = (32 + 24) * (16 + 24) * 4
    #expect(compact?.count == expectedBytes)
    pixels[2 * 4] = 0
    #expect(ScreenTextRecognizer.compactMenu(pixels, width: width, height: 16) == nil)
  }

  @Test func detectsMenuAcrossQuarterBoundary() {
    var pixels = [UInt8](repeating: 0, count: 640 * 400 * 4)
    for top in [32, 66, 100, 134] {
      for y in top..<(top + 32) {
        for x in [421, 450, 482, 514] {
          for dx in 0..<(x == 421 ? 6 : 13) where dx % 3 != 2 {
            pixels[(y * 640 + x + dx) * 4 + 1] = 255
          }
        }
      }
    }
    let bands = ScreenTextRecognizer.labelRegions(pixels)
    #expect(bands.count == 4)
    #expect(bands.allSatisfy { $0.rect.minX > 426 && $0.rect.minX <= 450 && $0.rect.maxX >= 527 })
  }

  @Test func separatesBothChoicesOrKeepsOriginal() {
    func label(_ x: Int, _ w: Int, _ text: String) -> ScreenTextLine {
      ScreenTextLine(text: text, rect: CGRect(x: CGFloat(x) / 640, y: 0.1,
                                              width: CGFloat(w) / 640, height: 0.05))
    }
    let joined = label(16, 272, "C 左の項目 D 右の項目")
    let left = label(32, 128, "左の項目")
    let right = label(184, 104, "右の項目")
    let next = label(480, 96, "外に出る")
    #expect(ScreenTextRecognizer.mergeLabels([joined, next], [left]) == [joined, next])
    #expect(ScreenTextRecognizer.mergeLabels([joined, next], [left, right]) == [next, left, right])
    #expect(ScreenTextRecognizer.mergeLabels([next], [left]) == [next, left])
  }

  @Test func preservesLongerReadWhenRetryDropsCharacters() {
    let rect = CGRect(x: 0.25, y: 0.1, width: 0.4, height: 0.06)
    let full = ScreenTextLine(text: "何故か俺とカームは愛し合う", rect: rect)
    let retry = ScreenTextLine(text: "何故かとカームは愛し合う", rect: rect)
    #expect(ScreenTextRecognizer.mergeLabels([full], [retry]) == [full])
    #expect(ScreenTextRecognizer.mergeLabels([retry], [full]) == [full])
  }

  @Test func splitsColorCodedChoicesAndInvertedRows() {
    var pixels = [UInt8](repeating: 0, count: 640 * 400 * 4)
    for y in 20..<40 {
      for start in [16, 168] {
        for x in start..<(start + 80) where x % 4 > 0 {
          let i = (640 * y + x) * 4
          pixels[i + (x < start + 16 ? 1 : 2)] = 255
        }
      }
    }
    for y in 42..<64 {
      for x in 400..<600 where y >= 62 || x >= 528 || x % 4 != 0 {
        let i = (640 * y + x) * 4
        pixels[i] = 255
      }
    }
    let regions = ScreenTextRecognizer.labelRegions(pixels)
    let choices = regions.filter(\.keyed).map { Int($0.rect.minX) }.sorted()
    #expect(choices == [32, 184])
    #expect(regions.contains { $0.rect.minY == 42 && $0.background == 255 })
  }

  @Test func threshold() {
    let binary = ScreenTextRecognizer.binaryPixels([127, 127, 127, 255, 128, 128, 128, 255])
    #expect(binary == [0, 0, 0, 255, 255, 255, 255, 255])
  }

  @Test func darkTextOnBlackIsKept() {
    let red: [UInt8] = [255, 0, 0]
    let white: [UInt8] = [255, 255, 255]
    var pixels = [UInt8](repeating: 0, count: 640 * 400 * 4)
    func fill(_ rows: some Sequence<Int>, _ columns: Range<Int>, _ color: [UInt8]) {
      for y in rows { for x in columns { pixels.replaceSubrange(((640 * y + x) * 4)..<((640 * y + x) * 4 + 3), with: color) } }
    }
    func visible(_ x: Int, _ y: Int) -> Bool {
      var binary = ScreenTextRecognizer.binaryPixels(pixels)
      ScreenTextRecognizer.addDarkText(pixels, to: &binary)
      return binary[(640 * y + x) * 4] != 0
    }
    // Four E-shaped glyphs, including a band with alternate blank scanlines.
    for top in [100, 200, 300] {
      for x in stride(from: 200, to: 264, by: 16) {
        for row in 0..<16 where top != 200 || row.isMultiple(of: 2) {
          let width = [0, 3, 7].contains(row / 2) ? 12 : 2
          fill([top + row], x..<(x + width), red)
        }
      }
    }
    #expect(visible(248, 108))
    #expect(!visible(100, 108))
    #expect(visible(248, 208))
    #expect(!visible(248, 209))

    // Sparse artwork can occupy much less than ten percent of the screen.
    fill(20..<36, 200..<300, red)
    fill(50..<52, 20..<620, red)
    fill(70..<86, 200..<212, red)
    #expect(!visible(250, 28))
    #expect(!visible(250, 50))
    #expect(!visible(205, 75))

    // Leave frames with visible ink untouched.
    fill(304..<312, 400..<500, white)
    #expect(!visible(248, 108))
    #expect(!visible(248, 308))
    #expect(visible(450, 308))
    fill(304..<312, 400..<500, [0, 0, 0])

    // Pictures keep the plain threshold.
    fill(0..<60, 0..<640, red)
    #expect(!visible(248, 108))
  }

  @Test func keepsMenuKeysOutsideTranslation() {
    func row(_ text: String, _ y: Int, x: Int = 458) -> ScreenTextLine {
      ScreenTextLine(text: text, rect: CGRect(x: CGFloat(x) / 640, y: CGFloat(y) / 400,
                                              width: 126.0 / 640, height: 21.0 / 400))
    }
    let rows = [row("1捜査に出かける", 100), row("２ 識別する", 122),
                row("資料室に行く", 144, x: 474), row("4. 検事に会う", 166),
                row("5手掛りを見る", 188), row("6容疑者を調べる", 210)]
    let result = ScreenTextRecognizer.menuBodies(rows)
    #expect(result.map(\.text) == ["捜査に出かける", "識別する", "資料室に行く",
                                   "検事に会う", "手掛りを見る", "容疑者を調べる"])
    #expect(result[2] == rows[2])
    #expect(result[0].rect.minX >= 472.0 / 640)
    #expect(abs(result[0].rect.maxX - rows[0].rect.maxX) < 0.0001)
    let prose = [row("19歳の日本人", 20), row("1人で歩く", 50), row("2時間後", 72),
                 row("3日目", 94, x: 120)]
    #expect(ScreenTextRecognizer.menuBodies(prose) == prose)
  }

  @Test func retriesMissedDoubleScanLabels() {
    var pixels = [UInt8](repeating: 0, count: 640 * 400 * 4)
    for y in 26..<46 {
      for x in 89..<152 where x % 4 != 0 {
        pixels[(y * 640 + x) * 4] = 255
      }
    }
    let area = CGRect(x: 89, y: 26, width: 63, height: 20)
    #expect(ScreenTextRecognizer.missedLabels(pixels, known: []) == [area])
    let known = ScreenTextLine(text: "商会", rect: CGRect(x: 0.18, y: 0.07, width: 0.05, height: 0.04))
    #expect(ScreenTextRecognizer.missedLabels(pixels, known: [known]).isEmpty)
    pixels[(27 * 640 + 89) * 4] = 0
    #expect(ScreenTextRecognizer.missedLabels(pixels, known: []).isEmpty)
  }

  /// Vision reports a failure to the completion handler and throws it too.
  /// Handling both used to resume a continuation twice and crash the app.
  @Test func visionFailureThrowsInsteadOfCrashing() async throws {
    // Vision rejects images this small.
    let image = try #require(ScreenTextRecognizer.createCGImage(from: [0, 0, 0, 255], width: 1, height: 1))
    await #expect(throws: (any Error).self) {
      try await ScreenTextRecognizer.recognizeText(in: image)
    }
  }
}
