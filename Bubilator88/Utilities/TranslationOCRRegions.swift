import CoreGraphics

nonisolated extension ScreenTextRecognizer {
  nonisolated struct LabelRegion: Sendable {
    let rect: CGRect
    let background: UInt32
    let keyed: Bool
    var foreground: UInt32?
  }

  /// Find flat panels from horizontal separators, independent of palette and position.
  /// A selected row can have a different background from the preceding separator.
  static func labelRegions(_ pixels: [UInt8]) -> [LabelRegion] {
    let rgb = pixels.withUnsafeBytes { bytes in
      (0..<(640 * 400)).map { bytes.loadUnaligned(fromByteOffset: $0 * 4, as: UInt32.self) & 0xffffff }
    }
    var candidates: [LabelRegion] = []
    var narrow: [LabelRegion] = []
    // Search from either separator. A panel edge can disappear into a wider
    // blank area at the first or last row of a menu.
    for separator in 0..<400 {
      var left = 0
      let base = separator * 640
      for right in 1...640 where right == 640 || rgb[base + right] != rgb[base + left] {
        defer { left = right }
        guard right - left >= 32 else { continue }
        let bg = rgb[base + left]
        // Exclude the partial cells occupied by dithered window borders.
        let compact = right - left < 88
        let columns = compact ? left..<right : ((left + 7) / 8 * 8)..<(right / 8 * 8)
        for direction in [-1, 1] {
          var boundary = separator + direction
          while (0..<400).contains(boundary) && abs(boundary - separator) <= 37 {
            let row = boundary * 640
            if !columns.contains(where: { rgb[row + $0] != rgb[row + columns.lowerBound] }) { break }
            boundary += direction
          }
          let rows = (min(boundary, separator) + 1)..<max(boundary, separator)
          guard (10...36).contains(rows.count) else { continue }
          // When the background changes, the bottom separator determines polarity.
          if direction == 1 && boundary < 400 && rgb[boundary * 640 + columns.lowerBound] != bg { continue }
          let parts = labelParts(rgb, columns: columns, rows: rows, background: bg)
          if compact || rows.count < 14 {
            narrow += parts
          } else {
            candidates += parts
          }
        }
      }
    }
    // A blank run within a glyph can also look like a separator.
    var accepted: [LabelRegion] = []
    for item in candidates.sorted(by: { $0.rect.width > $1.rect.width }) {
      if !accepted.contains(where: { $0.rect.intersects(item.rect) }) {
        accepted.append(item)
      }
    }
    // Relax the minimum panel size only for stacks with a common pitch.
    // Prefer existing regions if an edge of a glyph also looks like a separator.
    for item in narrow where !accepted.contains(where: { $0.rect.intersects(item.rect) }) {
      let r = item.rect
      let pitch = narrow.compactMap { other -> CGFloat? in
        let b = other.rect
        let delta = b.midY - r.midY
        guard abs(b.minX - r.minX) <= r.height / 3, abs(b.height - r.height) <= 2,
              abs(delta) >= r.height, abs(delta) <= 4 * r.height else { return nil }
        return delta
      }
      if pitch.contains(where: { d in
        pitch.contains { abs($0 + d) <= 2 || abs($0 - 2 * d) <= 2 }
      }) { accepted.append(item) }
    }
    return accepted.sorted { $0.rect.minY < $1.rect.minY }
  }

  private static func labelParts(_ rgb: [UInt32], columns: Range<Int>, rows: Range<Int>,
                                 background: UInt32) -> [LabelRegion] {
    var runs: [(start: Int, end: Int, color: UInt32, hasStroke: Bool)] = []
    var ink = 0
    var adjacentColumns = 0
    for x in columns {
      var color: UInt32?
      let previousInk = ink
      for y in rows {
        let pixel = rgb[y * 640 + x]
        if pixel == background { continue }
        if let color, color != pixel { return [] }
        color = pixel
        ink += 1
      }
      guard let color else { continue }
      if let last = runs.last, last.color == color, x - last.end <= 20,
         !(runs.count == 1 && last.end - last.start <= 14 && x - last.end >= 12) {
        adjacentColumns = x == last.end ? adjacentColumns + 1 : 1
        runs[runs.count - 1].end = x + 1
      } else {
        adjacentColumns = 1
        runs.append((x, x + 1, color, false))
      }
      // Repeated tiles can look like aligned labels. Isolated 2×2 dots
      // occupy at most two consecutive columns and two pixels per column.
      if adjacentColumns >= 3 || ink - previousInk >= 3 {
        runs[runs.count - 1].hasStroke = true
      }
    }
    guard !runs.isEmpty, runs.count <= 8, ink < rows.count * columns.count / 2 else { return [] }
    var result: [LabelRegion] = []
    var key = false
    for run in runs {
      let width = run.end - run.start
      if width <= 16 {
        key = true
        continue
      }
      guard run.hasStroke else { continue }
      let x = max(columns.lowerBound, run.start / 8 * 8)
      let end = min(columns.upperBound, (run.end + 7) / 8 * 8)
      // A solid edge across a label belongs to the panel, not the glyphs.
      if [rows.lowerBound, rows.upperBound - 1].contains(where: { row in
        (x..<end).allSatisfy { rgb[row * 640 + $0] != background }
      }) { continue }
      let rect = CGRect(x: x, y: rows.lowerBound, width: end - x, height: rows.count)
      result.append(LabelRegion(rect: rect, background: background, keyed: key))
      key = false
    }
    return result
  }

  /// Remove blank cells in a doubled, monospaced label. Rebuild its contours
  /// from native dots before interpolation, preserving the original overlay width.
  static func compactMenu(_ pixels: [UInt8], width: Int, height: Int) -> [UInt8]? {
    guard width.isMultiple(of: 16), height.isMultiple(of: 2) else { return nil }
    var columns: [Int] = []
    for start in stride(from: 0, to: width, by: 16) {
      var empty = true
      for y in stride(from: 0, to: height, by: 2) {
        for x in stride(from: start, to: start + 16, by: 2) {
          let i = (y * width + x) * 4
          let j = i + width * 4
          let p = pixels[i]
          guard pixels[i + 4] == p, pixels[j] == p, pixels[j + 4] == p else { return nil }
          if p != 0 { empty = false }
        }
      }
      if !empty { columns += stride(from: start, to: start + 16, by: 2) }
    }
    guard columns.count >= 16, columns.count * 2 < width else { return nil }
    let w = columns.count + 12
    let h = height / 2 + 12
    var dots = [UInt8](repeating: 0, count: w * h * 4)
    for i in stride(from: 3, to: dots.count, by: 4) { dots[i] = 255 }
    for row in 0..<(height / 2) {
      for (col, x) in columns.enumerated() {
        let value = pixels[(row * 2 * width + x) * 4]
        let d = ((row + 6) * w + col + 6) * 4
        dots[d] = value
        dots[d + 1] = value
        dots[d + 2] = value
      }
    }
    return scale2x(dots, width: w, height: h)
  }

  static func regionReadings(_ region: LabelRegion, pixels: [UInt8], cache: CropCache, height: Int,
                                 extra: Int = 0, compact: Bool = false) async -> [ScreenTextLine.Reading]? {
    let crop = regionCrop(region, pixels: pixels, height: height, extra: extra, compact: compact)
    guard let lines = await cache.scan(crop) else { return nil }
    return joinedReadings(lines)
  }

  static func regionCrop(_ region: LabelRegion, pixels: [UInt8], height: Int,
                         extra: Int = 0, compact: Bool = false) -> Crop {
    let x = Int(region.rect.minX)
    let y = Int(region.rect.minY)
    let w = Int(region.rect.width)
    let h = Int(region.rect.height)
    let width = w + 24 + extra
    var crop = [UInt8](repeating: 0, count: width * (height + 24) * 4)
    for i in stride(from: 3, to: crop.count, by: 4) { crop[i] = 255 }
    for row in 0..<height {
      let src = ((y + row * h / height) * 640 + x) * 4
      for col in 0..<w {
        let i = src + col * 4
        let rgb = UInt32(pixels[i]) | UInt32(pixels[i + 1]) << 8 | UInt32(pixels[i + 2]) << 16
        if region.foreground.map({ rgb == $0 }) ?? (rgb != region.background) {
          let d = ((row + 12) * width + col + 12) * 4
          crop[d] = 255
          crop[d + 1] = 255
          crop[d + 2] = 255
        }
      }
    }
    var scanWidth = width
    if compact {
      var raw: [UInt8] = []
      for row in 0..<h {
        let start = ((row + 12) * width + 12) * 4
        raw += crop[start..<(start + w * 4)]
      }
      if let compact = compactMenu(raw, width: w, height: h) {
        crop = compact
        scanWidth = crop.count / (height + 24) / 4
      }
    }
    return Crop(pixels: crop, width: scanWidth)
  }

  static func joinedReadings(_ lines: [ScreenTextLine]) -> [ScreenTextLine.Reading]? {
    let text = lines.sorted { $0.rect.minX < $1.rect.minX }.map(\.text).joined()
    guard text.count >= 2, text.contains(#/[ぁ-んァ-ヶ一-龯]/#) else { return nil }
    if lines.count == 1 { return lines[0].readings }
    let confidence = lines.compactMap { $0.readings.first?.confidence }.min() ?? 0
    return [.init(text: text, confidence: confidence)]
  }

  /// A row of keyboard shortcuts can use arbitrary keys. Keep each body
  /// separate, but join spaced words belonging to the same key.
  static func horizontalChoices(_ regions: [LabelRegion], pixels: [UInt8], cache: CropCache) async -> [ScreenTextLine] {
    let keyed = regions.filter { $0.keyed && $0.rect.width >= 32 }
    let anchors = keyed.filter { item in
      keyed.filter { abs($0.rect.midY - item.rect.midY) <= 3 }.count >= 3
    }
    guard !anchors.isEmpty else { return [] }
    var labels: [ScreenTextLine] = []
    for item in keyed where anchors.contains(where: {
      $0.rect.minX == item.rect.minX && abs($0.rect.midY - item.rect.midY) <= 64 &&
        abs($0.rect.height - item.rect.height) <= 2
    }) {
      let onMainRow = anchors.contains { $0.rect == item.rect }
      var box = item.rect
      let rest = regions.filter {
        $0.rect.minX >= item.rect.maxX && abs($0.rect.midY - item.rect.midY) <= 3
      }.sorted { $0.rect.minX < $1.rect.minX }
      var words: [String] = []
      for part in [item] + rest {
        if part.rect != item.rect && (part.keyed || part.rect.minX - box.maxX > 24) { break }
        let height = Int(part.rect.height) + (onMainRow ? 2 : 0)
        guard let word = await regionReadings(part, pixels: pixels, cache: cache, height: height)?.first?.text else {
          words.removeAll()
          break
        }
        box = box.union(part.rect)
        words.append(word)
      }
      if !words.isEmpty {
        labels.append(ScreenTextLine(text: words.joined(), rect: box.applying(
          CGAffineTransform(scaleX: 1.0 / 640, y: 1.0 / 400))))
      }
    }
    return labels
  }

  /// Require both ends to match the ink. Short labels and attached menu
  /// shortcuts still need a separate pass even with maximum confidence.
  static func canReuseLabel(_ line: ScreenTextLine, in box: CGRect, menu: Bool) -> Bool {
    guard line.readings.first?.confidence == 1,
          abs(line.rect.minX * 640 - box.minX) < 8, abs(line.rect.maxX * 640 - box.maxX) < 8,
          abs(line.rect.midY * 400 - box.midY) < 6 else { return false }
    if line.text.hasPrefix("「") { return !menu && line.text.hasSuffix("」") }
    if menu, let first = line.text.first, first.isASCII || first.isNumber { return false }
    return line.text.filter { !$0.isWhitespace }.count >= 3 && line.text.contains(#/[ぁ-んァ-ヶ一-龯]/#)
  }

  /// Choose the sampling height from the layout. Dense two-column labels
  /// and doubled dialogue benefit from a shorter aspect than single-column menus.
  static func readLabels(_ pixels: [UInt8], regions: [LabelRegion], full: [ScreenTextLine],
                         cache: CropCache) async -> [ScreenTextLine] {
    var labels = await horizontalChoices(regions, pixels: pixels, cache: cache)
    for region in regions {
      let box = region.rect
      let w = Int(box.width)
      let h = Int(box.height)
      if labels.contains(where: { $0.rect.applying(CGAffineTransform(scaleX: 640, y: 400)).intersects(box) }) {
        continue
      }
      let aligned = regions.filter {
        abs($0.rect.minX - box.minX) <= 5 && abs($0.rect.midY - box.midY) <= 80 &&
          abs($0.rect.height - box.height) <= 5
      }
      let paired = region.keyed && regions.contains {
        $0.keyed && $0.rect.width >= 32 && abs($0.rect.midY - box.midY) <= 3 && abs($0.rect.minX - box.minX) > 32
      }
      let menu = w <= 192 && (region.keyed || aligned.contains(where: { $0.keyed }) || w <= 80)
        && (aligned.count >= 3 || (aligned.count >= 2 && paired))
      let dialogue = w >= 240 && full.contains {
        abs($0.rect.midY * 400 - box.midY) < 6 && abs($0.rect.minX * 640 - box.minX) < 12 &&
          $0.text.hasPrefix("「")
      }
      let paragraph = aligned.count >= 3 && !menu && h >= 20 &&
        aligned.contains { $0.rect.width >= 192 }
      guard menu || dialogue || paragraph else { continue }
      let doubled = hasPairedRows(pixels, box: box)
      var target = h
      var extra = 0
      if doubled {
        if paragraph {
          extra = 16
        } else if dialogue {
          target = h / 2
        } else if paired {
          target = h * 3 / 5
        } else if h <= 16 {
          target = h + 1
        } else if h <= 18 {
          extra = 16
        } else if h <= 22 {
          target = h * 5 / 4
        }
      }
      let rect = box.applying(CGAffineTransform(scaleX: 1.0 / 640, y: 1.0 / 400))
      let original = full.first {
        abs($0.rect.midY * 400 - box.midY) < 6 && abs($0.rect.minX * 640 - box.minX) < 8
      }
      if let original, canReuseLabel(original, in: box, menu: menu) {
        labels.append(ScreenTextLine(text: original.text, rect: rect))
        continue
      }
      let prefix = original?.text
      var candidate: String?
      for height in target == h ? [h] : [target, h] {
        let readings = await regionReadings(region, pixels: pixels, cache: cache, height: height,
                                            extra: extra, compact: menu && doubled && height == h && extra > 0)
        guard let readings, let text = readings.first?.text else { continue }
        // Prefer a completion that preserves a previously detected prefix.
        if candidate != nil {
          if let prefix, text.hasPrefix(prefix) { candidate = text }
          break
        }
        // Compare like-for-like observations only. A merged line, a bare
        // shortcut, or a fragment cannot vote against a complete crop.
        if let original, !original.readings.isEmpty, abs(original.rect.width * 640 - box.width) < 8,
           original.text.count == text.count, original.text != text {
          candidate = selectReading([readings, original.readings])
        } else {
          candidate = text
        }
        guard menu, let prefix, prefix.count >= 2, text.count > prefix.count,
              !text.hasPrefix(prefix) else { break }
      }
      if let candidate { labels.append(ScreenTextLine(text: candidate, rect: rect)) }
    }
    return labels
  }
}
