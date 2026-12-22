import CoreGraphics
import Foundation

nonisolated extension ScreenTextRecognizer {
  /// Rank complete readings, counting each spelling once per recognition pass.
  /// Preserve the initial reading on ties and reject truncated retries.
  static func selectReading(_ passes: [[ScreenTextLine.Reading]]) -> String? {
    guard let first = passes.first?.first else { return nil }
    func key(_ text: String) -> String {
      text.precomposedStringWithCompatibilityMapping.filter { !$0.isWhitespace }
    }
    let baseline = key(first.text)
    var scores: [String: Float] = [:]
    var spellings: [String: String] = [:]
    var order: [String] = []
    for pass in passes {
      var seen = Set<String>()
      for (rank, reading) in pass.enumerated() {
        let normalized = key(reading.text)
        guard normalized.count >= baseline.count, seen.insert(normalized).inserted else { continue }
        // A clipped bracket is easily read as a digit. Do not reattach
        // shortcut numbers to a body that had no numeric prefix.
        if normalized.first?.isNumber == true && baseline.first?.isNumber != true { continue }
        if normalized != baseline && !normalized.contains(#/[ぁ-んァ-ヶ一-龯]/#) { continue }
        if spellings[normalized] == nil {
          spellings[normalized] = reading.text
          order.append(normalized)
        }
        // Vision often gives identical confidence to several alternatives.
        scores[normalized, default: 0] += (1 + reading.confidence) / Float(rank + 1)
      }
    }
    return order.max { scores[$0, default: 0] < scores[$1, default: 0] }.flatMap { spellings[$0] }
  }
}

nonisolated extension ScreenTextRecognizer {
  nonisolated struct InkRegion {
    let rect: CGRect
    let color: UInt32
  }

  /// Use the observation as a seed, not a clipping boundary. Project one
  /// foreground color at a time so the background need not be uniform.
  static func projectInk(_ pixels: [UInt8], seed: CGRect) -> InkRegion? {
    let box = seed.integral.intersection(CGRect(x: 0, y: 0, width: 640, height: 400))
    guard box.width >= 16, box.height >= 8 else { return nil }
    let xs = Int(box.minX)..<Int(box.maxX)
    let ys = Int(box.minY)..<Int(box.maxY)
    func color(_ x: Int, _ y: Int) -> UInt32 {
      let i = (y * 640 + x) * 4
      return UInt32(pixels[i]) | UInt32(pixels[i + 1]) << 8 | UInt32(pixels[i + 2]) << 16
    }
    var counts: [UInt32: Int] = [:]
    for y in ys {
      for x in xs { counts[color(x, y), default: 0] += 1 }
    }
    let area = xs.count * ys.count
    let inks = counts.filter { $0.value * 20 >= area && $0.value * 2 < area }
      .sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
    for (ink, _) in inks.prefix(4) {
      func active(_ y: Int) -> Bool { xs.contains { color($0, y) == ink } }
      var top = Int(box.midY)
      var bottom = top
      let limit = ys.count * 3 / 2
      while top > 0 && bottom - top <= limit && active(top - 1) { top -= 1 }
      while bottom < 400 && bottom - top <= limit && active(bottom) { bottom += 1 }
      let height = bottom - top
      guard height <= limit && height * 2 >= ys.count else { continue }
      func occupied(_ x: Int) -> Bool { (top..<bottom).contains { color(x, $0) == ink } }
      guard var left = xs.first(where: occupied), var right = xs.last(where: occupied),
            right - left >= xs.count / 2 else { continue }
      let gap = max(3, height / 2)
      var x = left - 1
      while x >= 0 && left - x <= gap && xs.lowerBound - x <= height * 2 {
        if occupied(x) { left = x }
        x -= 1
      }
      x = right + 1
      while x < 640 && x - right <= gap && x - xs.upperBound <= height * 2 {
        if occupied(x) { right = x }
        x += 1
      }
      let rect = CGRect(x: left, y: top, width: right - left + 1, height: height)
      return InkRegion(rect: rect, color: ink)
    }
    return nil
  }

  /// When adjacent lines touch, use the observation height and add horizontal
  /// breathing room for a narrow leading glyph clipped by the detector.
  static func tightRegion(_ box: CGRect) -> LabelRegion {
    let pad = floor(box.height / 3)
    let rect = CGRect(x: floor(box.minX) - pad, y: box.midY.rounded() - floor(box.height / 2),
                      width: floor(box.width) + 2 * pad, height: floor(box.height))
    return LabelRegion(rect: rect.intersection(CGRect(x: 0, y: 0, width: 640, height: 400)),
                       background: 0, keyed: false)
  }

  /// Compare pixels before changing the aspect ratio of a display-space crop.
  static func hasPairedRows(_ pixels: [UInt8], box: CGRect) -> Bool {
    let count = Int(box.width) * 4
    return Int(box.height).isMultiple(of: 2) &&
      stride(from: Int(box.minY), to: Int(box.maxY), by: 2).allSatisfy { row in
        let i = (row * 640 + Int(box.minX)) * 4
        return pixels[i..<(i + count)].elementsEqual(pixels[(i + 2560)..<(i + 2560 + count)])
      }
  }

  /// Recheck uncertain observations not already replaced by the layout pass.
  /// Bound the number of additional Vision requests on busy screens.
  static func refineReadings(_ lines: [ScreenTextLine], pixels: [UInt8], cache: CropCache) async -> [ScreenTextLine] {
    let scale = CGAffineTransform(scaleX: 640, y: 400)
    var result = lines
    var budget = 10
    for (index, line) in lines.enumerated() {
      guard budget > 0, let first = line.readings.first, first.confidence < 1,
            line.text.count >= 2, line.text.contains(#/[ぁ-んァ-ヶ一-龯]/#) else { continue }
      let box = line.rect.applying(scale)
      guard box.width >= 16, box.height >= 8, box.height <= 52 else { continue }
      let ink = projectInk(pixels, seed: box)
      let region = ink.map { LabelRegion(rect: $0.rect, background: 0, keyed: false, foreground: $0.color) }
        ?? tightRegion(box)
      guard !region.rect.isEmpty, region.rect.height >= 8 else { continue }
      let overlaps = lines.indices.contains { other in
        guard other != index else { return false }
        let r = lines[other].rect.applying(scale)
        return r.intersection(region.rect).width > r.width / 3 && abs(region.rect.midY - r.midY) < r.height / 2
      }
      guard !overlaps else { continue }
      let h = Int(region.rect.height)
      var passes = [line.readings]
      let doubled = ink != nil && hasPairedRows(pixels, box: region.rect)
      // Avoid downsampling below the native height of a full-width glyph.
      let heights = doubled && h >= 28 ? [h / 2, h * 3 / 4] : [h, h * 5 / 4]
      // Stack both heights only for short labels. Long lines lose accuracy
      // when Vision sees both variants in the same image.
      let variants = heights.prefix(budget)
      let groups = region.rect.width <= 192 ? await scanCrops(variants.map {
        regionCrop(region, pixels: pixels, height: $0)
      }, cache: cache) : []
      for (i, height) in variants.enumerated() {
        budget -= 1
        let reading = groups.isEmpty ? await regionReadings(region, pixels: pixels, cache: cache, height: height)
          : joinedReadings(groups[i])
        guard let readings = reading else { continue }
        passes.append(readings)
        if readings.first?.text == line.text { break }
      }
      guard passes.count > 1, let chosen = selectReading(passes), chosen != line.text else { continue }
      result[index] = ScreenTextLine(text: chosen, rect: line.rect.union(region.rect.applying(scale.inverted())))
    }
    return result
  }
}
