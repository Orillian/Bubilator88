import CoreGraphics
import Testing
@testable import Bubilator88

struct TranslationOCRTests {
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
}
