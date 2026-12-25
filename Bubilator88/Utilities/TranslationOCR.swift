import CoreGraphics
import Foundation

/// Translation-only preprocessing for the renderer's 640×400 RGBA frames.
nonisolated extension ScreenTextRecognizer {
  static func binaryPixels(_ pixels: [UInt8]) -> [UInt8] {
    var result = pixels
    for i in stride(from: 0, to: pixels.count, by: 4) {
      let luma = 77 * Int(pixels[i]) + 150 * Int(pixels[i + 1]) + 29 * Int(pixels[i + 2])
      let value: UInt8 = luma >= 128 * 256 ? 255 : 0
      result[i] = value
      result[i + 1] = value
      result[i + 2] = value
      result[i + 3] = 255
    }
    return result
  }

  /// Recover dark prompts only when thresholding erased the entire screen.
  /// A few colored pixels on black can also be sprites or borders.
  static func addDarkText(_ pixels: [UInt8], to binary: inout [UInt8]) {
    let rowBytes = 640 * 4
    let rows = pixels.count / rowBytes
    func isInk(_ i: Int) -> Bool { pixels[i] | pixels[i + 1] | pixels[i + 2] != 0 }
    var inked = [Bool](repeating: false, count: rows)
    var total = 0
    for y in 0..<rows {
      for i in stride(from: y * rowBytes, to: (y + 1) * rowBytes, by: 4) where isInk(i) {
        guard binary[i] == 0 else { return }
        inked[y] = true
        total += 1
        guard total <= rows * 640 / 10 else { return }
      }
    }

    var y = 0
    while y < rows {
      guard inked[y] else { y += 1; continue }
      let top = y
      // A 200-line display can have a blank scanline between rows of ink.
      while y < rows, inked[y] || (y + 1 < rows && inked[y + 1]) { y += 1 }
      let height = y - top
      guard (8...32).contains(height) else { continue }
      let active = (top..<y).filter { inked[$0] }
      // Project ink onto columns. Require several separate glyphs reaching
      // both the top and bottom of the band, with space between strokes.
      var glyphs = 0
      var x = 0
      while x < 640 {
        let left = x
        var count = 0
        var first = y
        var last = top
        while x < 640 {
          let before = count
          for row in active where isInk(row * rowBytes + x * 4) {
            first = min(first, row)
            last = max(last, row)
            count += 1
          }
          if count == before { break }
          x += 1
        }
        let width = x - left
        if (2...height * 2).contains(width), first == top, last == y - 1,
           count * 3 <= width * active.count * 2 {
          glyphs += 1
        }
        x += 1
      }
      guard glyphs >= 4 else { continue }
      for i in stride(from: top * rowBytes, to: y * rowBytes, by: 4) where isInk(i) {
        binary[i] = 255
        binary[i + 1] = 255
        binary[i + 2] = 255
      }
    }
  }

  /// Leave the original key visible when Vision joins a menu number to its label.
  /// Require three aligned numbered rows with consistent spacing, allowing gaps.
  static func menuBodies(_ lines: [ScreenTextLine]) -> [ScreenTextLine] {
    let items = lines.enumerated().compactMap { index, line -> (index: Int, key: Int, body: String)? in
      guard let match = line.text.wholeMatch(of: #/\s*([0-9０-９])\s*[.．:：、)）]?\s*([^0-9０-９\s].*)/#),
            let key = match.1.first?.wholeNumberValue,
            match.2.contains(where: { $0.isLetter && !$0.isASCII }) else { return nil }
      return (index, key, String(match.2))
    }
    var result = lines
    for item in items {
      let rect = lines[item.index].rect
      var steps: [(key: Int, pitch: CGFloat)] = []
      for other in items where other.key != item.key {
        let r = lines[other.index].rect
        let pitch = (r.midY - rect.midY) * 400 / CGFloat(other.key - item.key)
        guard abs(r.minX - rect.minX) * 640 <= 5, (12...36).contains(pitch) else { continue }
        steps.append((other.key, pitch))
      }
      guard steps.contains(where: { a in
        steps.contains { b in a.key != b.key && abs(a.pitch - b.pitch) <= 3 }
      }) else { continue }

      // Estimate one character cell from the line, excluding OCR whitespace.
      let count = lines[item.index].text.filter { !$0.isWhitespace }.count
      let inset = min(16.0 / 640, rect.width / CGFloat(count))
      let body = CGRect(x: rect.minX + inset, y: rect.minY, width: rect.width - inset, height: rect.height)
      result[item.index] = ScreenTextLine(text: item.body, rect: body)
    }
    return result
  }

  /// Replace a joined observation only if the recovered labels span both ends.
  static func mergeLabels(_ full: [ScreenTextLine], _ labels: [ScreenTextLine]) -> [ScreenTextLine] {
    var rejected = Set<Int>()
    var replacements: [Int: [Int]] = [:]
    for (i, line) in full.enumerated() {
      let r = line.rect
      let hits = labels.indices.filter {
        let box = labels[$0].rect
        return abs(box.midY - r.midY) < max(box.height, r.height) * 0.48 &&
          box.intersection(r).width > min(box.width, r.width) * 0.3
      }
      guard !hits.isEmpty else { continue }
      let span = hits.reduce(CGRect.null) { $0.union(labels[$1].rect) }
      // A separately cropped body omits its shortcut and inter-word spacing.
      let keyed = line.text.first?.isNumber == true && span.minX - r.minX >= 12.0 / 640
      let body = line.text.dropFirst(keyed ? 1 : 0)
      let shortened = hits.count == 1 && r.width >= 192.0 / 640 &&
        labels[hits[0]].text.filter { !$0.isWhitespace }.count <
        body.filter { !$0.isWhitespace && !(keyed && $0.isPunctuation) }.count
      // Vision can attach the next shortcut to the end of this label.
      let trailingKey = line.text.last?.isNumber == true && labels.contains {
        abs($0.rect.midY - r.midY) < 0.01 && $0.rect.minX >= r.maxX - 0.001 &&
          $0.rect.minX - r.maxX <= 33.0 / 640
      }
      let rightAllowance: CGFloat = trailingKey ? 49 : 12
      if shortened || span.minX - r.minX > 32.5 / 640 || r.maxX - span.maxX > rightAllowance / 640 {
        rejected.formUnion(hits)
      } else {
        replacements[i] = hits
      }
    }
    let kept = full.indices.filter { i in
      guard let hits = replacements[i] else { return true }
      return !rejected.isDisjoint(with: hits)
    }.map { full[$0] }
    return kept + labels.indices.filter { !rejected.contains($0) }.map { labels[$0] }
  }
}

nonisolated extension ScreenTextRecognizer {
  /// Find panels in the original colors while Vision reads the binary frame.
  static func translationLines(_ pixels: [UInt8], cache: CropCache = CropCache()) async -> [ScreenTextLine]? {
    guard pixels.count == 640 * 400 * 4 else { return nil }
    async let regions = labelRegions(pixels)
    var binary = binaryPixels(pixels)
    addDarkText(pixels, to: &binary)
    guard let full = await scanBinary(binary, width: 640, height: 400) else { return nil }
    let bodies = menuBodies(await splitTallObservations(full, binary: binary, cache: cache))
    let labels = await readLabels(pixels, regions: regions, full: bodies, cache: cache)
    let merged = await refineReadings(mergeLabels(bodies, labels), pixels: pixels, cache: cache)
    let missed = missedLabels(binary, known: merged)
    let recovered = await scanBands(missed, in: binary, cache: cache, step: 2)
    return merged + recovered.filter { $0.text.contains(#/[ぁ-んァ-ヶ一-龯]/#) }
  }

  /// A large observation can span several tightly stacked lines. Look for
  /// repeated sparse baselines inside a continuous band of nonblank pixels.
  static func touchingRows(_ binary: [UInt8], around box: CGRect) -> [CGRect] {
    guard box.height * 400 >= 48, box.width >= 0.4 else { return [] }
    let center = Int(box.midY * 400)
    guard (0..<400).contains(center) else { return [] }
    func ink(_ y: Int) -> Int {
      let start = y * 640 * 4
      var count = 0
      for i in stride(from: start, to: start + 2560, by: 4) where binary[i] != 0 {
        count += 1
      }
      return count
    }
    var top = center
    var bottom = center
    while top > 0 && ink(top - 1) > 0 { top -= 1 }
    while bottom < 400 && ink(bottom) > 0 { bottom += 1 }
    let height = bottom - top
    guard (40...180).contains(height) else { return [] }
    let counts = (top..<bottom).map(ink)
    let mean = counts.reduce(0, +) / height
    guard mean >= 24 && mean < 320 else { return [] }
    for n in 2...6 where height.isMultiple(of: n) {
      let pitch = height / n
      guard (16...36).contains(pitch) else { continue }
      let starts = (0..<n).map { $0 * pitch }
      guard starts.allSatisfy({ counts[$0] * 3 < mean && counts[$0 + 1] * 3 < mean }) else { continue }
      return starts.map { CGRect(x: 0, y: top + $0, width: 640, height: pitch) }
    }
    return []
  }

  /// Keep the original observations unless every row yields Japanese text.
  private static func splitTallObservations(_ lines: [ScreenTextLine], binary: [UInt8], cache: CropCache) async -> [ScreenTextLine] {
    var result = lines
    var attempted = Set<CGFloat>()
    for line in lines where line.text.contains(#/[ぁ-んァ-ヶ一-龯]/#) {
      let rows = touchingRows(binary, around: line.rect)
      guard let first = rows.first, let last = rows.last, attempted.insert(first.minY).inserted else { continue }
      let region = first.union(last)
      let hits = await scanBands(rows, in: binary, cache: cache, step: 1, pad: 16)
      let valid = rows.allSatisfy { row in
        hits.contains { row.minY <= $0.rect.midY * 400 && $0.rect.midY * 400 < row.maxY &&
          $0.text.count >= 2 && $0.text.contains(#/[ぁ-んァ-ヶ一-龯]/#) }
      }
      guard valid else { continue }
      result.removeAll { region.minY <= $0.rect.midY * 400 && $0.rect.midY * 400 < region.maxY }
      result += hits
    }
    return result
  }

  /// Find isolated labels enclosed by blank scanlines. Only collapse paired
  /// scanlines when both rows of every pair actually match in the label.
  static func missedLabels(_ binary: [UInt8], known: [ScreenTextLine]) -> [CGRect] {
    let covered = known.map { $0.rect.applying(CGAffineTransform(scaleX: 640, y: 400)) }
    var result: [CGRect] = []
    func ink(_ x: Int, _ y: Int) -> Bool { binary[(640 * y + x) * 4] != 0 }
    for top in stride(from: 2, through: 388, by: 2) {
      var left = 0
      for right in 0...640 where right == 640 || ink(right, top - 1) {
        defer { left = right + 1 }
        guard right - left >= 40 else { continue }
        let columns = left..<right
        guard columns.contains(where: { ink($0, top) }),
              let bottom = stride(from: top + 2, through: min(top + 32, 398), by: 2)
                .first(where: { y in !columns.contains(where: { ink($0, y) }) }),
              bottom - top >= 16 else { continue }
        let rows = stride(from: top, to: bottom, by: 2)
        var start = right
        var end = left
        for x in left...right {
          if x < right && rows.contains(where: { ink(x, $0) }) {
            start = min(start, x)
            end = x + 1
          } else if start < end && (x == right || x - end >= 7) {
            let box = CGRect(x: start, y: top, width: end - start, height: bottom - top)
            if (40...192).contains(end - start), !covered.contains(where: { $0.intersects(box) }),
               rows.allSatisfy({ y in (start..<end).allSatisfy { ink($0, y) == ink($0, y + 1) } }) {
              result.append(box)
            }
            start = right
          }
        }
      }
    }
    return result
  }

  /// An opaque RGBA image with blank margins around the text.
  nonisolated struct Crop {
    let pixels: [UInt8]
    let width: Int
    var height: Int { pixels.count / (width * 4) }
  }

  /// Session-local LRU of Vision inputs. Boxes stay relative to the crop so
  /// the same text can move without reusing the previous screen position.
  actor CropCache {
    private let byteLimit: Int
    private var bytes = 0
    private var entries: [(crop: Crop, lines: [ScreenTextLine])] = []

    init(byteLimit: Int = 4 * 1024 * 1024) {
      self.byteLimit = byteLimit
    }

    func scan(_ crop: Crop, recognize: @Sendable (Crop) async -> [ScreenTextLine]? = {
      await ScreenTextRecognizer.scanBinary($0.pixels, width: $0.width, height: $0.height)
    }) async -> [ScreenTextLine]? {
      if let index = entries.lastIndex(where: {
        $0.crop.width == crop.width && $0.crop.pixels == crop.pixels
      }) {
        let hit = entries.remove(at: index)
        entries.append(hit)
        return hit.lines
      }
      guard let lines = await recognize(crop) else { return nil }
      let size = crop.pixels.count
      guard size <= byteLimit, !Task.isCancelled else { return lines }
      while bytes + size > byteLimit || entries.count >= 64 {
        bytes -= entries.removeFirst().crop.pixels.count
      }
      entries.append((crop, lines))
      bytes += size
      return lines
    }
  }

  /// Stack padded crops vertically. Cap sheet height to keep small text detectable.
  static func scanCrops(_ crops: [Crop], cache: CropCache) async -> [[ScreenTextLine]] {
    guard let width = crops.map(\.width).max() else { return [] }
    if crops.count == 1 {
      return [await cache.scan(crops[0]) ?? []]
    }
    let height = crops.reduce(0) { $0 + $1.height }
    if height > 400 {
      let mid = crops.count / 2
      let first = await scanCrops(Array(crops[..<mid]), cache: cache)
      return first + (await scanCrops(Array(crops[mid...]), cache: cache))
    }
    var sheet = [UInt8](repeating: 0, count: width * height * 4)
    for i in stride(from: 3, to: sheet.count, by: 4) { sheet[i] = 255 }
    var top = 0
    for crop in crops {
      let count = crop.width * 4
      for y in 0..<crop.height {
        let dst = (top + y) * width * 4
        sheet.replaceSubrange(dst..<(dst + count), with: crop.pixels[(y * count)..<((y + 1) * count)])
      }
      top += crop.height
    }
    let lines = await cache.scan(Crop(pixels: sheet, width: width)) ?? []
    return splitSheet(lines, crops: crops, width: width, height: height)
  }

  static func splitSheet(_ lines: [ScreenTextLine], crops: [Crop], width: Int, height: Int) -> [[ScreenTextLine]] {
    var top = 0
    return crops.map { crop in
      defer { top += crop.height }
      return lines.compactMap { line -> ScreenTextLine? in
        let rect = line.rect.applying(CGAffineTransform(scaleX: CGFloat(width), y: CGFloat(height)))
          .offsetBy(dx: 0, dy: -CGFloat(top))
        guard rect.midY >= 0, rect.midY < CGFloat(crop.height), rect.midX < CGFloat(crop.width) else { return nil }
        let box = rect.applying(CGAffineTransform(scaleX: 1 / CGFloat(crop.width), y: 1 / CGFloat(crop.height)))
        return ScreenTextLine(text: line.text, rect: box, readings: line.readings)
      }
    }
  }

  private static func scanBands(_ bands: [CGRect], in binary: [UInt8], cache: CropCache, step: Int, pad: Int = 12) async -> [ScreenTextLine] {
    let crops = bands.map { band in
      let width = Int(band.width) + 2 * pad
      let height = Int(band.height) / step + 2 * pad
      var crop = [UInt8](repeating: 0, count: width * height * 4)
      for i in stride(from: 3, to: crop.count, by: 4) { crop[i] = 255 }
      for y in 0..<(Int(band.height) / step) {
        let src = ((Int(band.minY) + y * step) * 640 + Int(band.minX)) * 4
        let dst = ((pad + y) * width + pad) * 4
        let count = Int(band.width) * 4
        crop.replaceSubrange(dst..<(dst + count), with: binary[src..<(src + count)])
      }
      return Crop(pixels: crop, width: width)
    }
    let groups = await scanCrops(crops, cache: cache)
    var labels: [ScreenTextLine] = []
    for (index, band) in bands.enumerated() {
      let width = crops[index].width
      let height = crops[index].height
      let lines = groups[index]
      for line in lines {
        let r = line.rect
        let rect = CGRect(
          x: (band.minX - CGFloat(pad) + r.minX * CGFloat(width)) / 640,
          y: (band.minY + (r.minY * CGFloat(height) - CGFloat(pad)) * CGFloat(step)) / 400,
          width: r.width * CGFloat(width) / 640,
          height: r.height * CGFloat(height * step) / 400)
        if band.width == 640 {
          // Vision includes some padding in its boxes. Adjacent rows share no margin.
          let bounds = band.applying(CGAffineTransform(scaleX: 1.0 / 640, y: 1.0 / 400))
          let clipped = rect.intersection(bounds)
          if !clipped.isEmpty { labels.append(ScreenTextLine(text: line.text, rect: clipped)) }
        } else {
          labels.append(ScreenTextLine(text: line.text, rect: rect))
        }
      }
    }
    return labels
  }

  static func scanBinary(_ pixels: [UInt8], width: Int, height: Int) async -> [ScreenTextLine]? {
    guard let image = createCGImage(from: pixels, width: width, height: height) else { return nil }
    let w = width * 4
    let h = height * 4
    var scaled = [UInt8](repeating: 0, count: w * h * 4)
    let drawn = scaled.withUnsafeMutableBytes { raw in
      guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h,
                                bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
      ctx.interpolationQuality = .low
      ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
      return true
    }
    guard drawn else { return nil }
    for i in stride(from: 0, to: scaled.count, by: 4) {
      let value = 255 - scaled[i]
      scaled[i] = value
      scaled[i + 1] = value
      scaled[i + 2] = value
    }
    guard let input = createCGImage(from: scaled, width: w, height: h) else { return nil }
    return try? await recognizeText(in: input, limit: 5)
  }
}
