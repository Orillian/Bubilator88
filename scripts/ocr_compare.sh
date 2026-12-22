#!/bin/bash
# Run the app's Vision pipeline and compare pixel aspect ratios on raw RGB PPMs.
# Optional ROI=x,y,width,height uses 640x400 display coordinates.
# Usage: bash scripts/ocr_compare.sh /path/to/*.ppm
set -eu
work=$(mktemp -d)
trap 'rm -f "$work/main.swift" "$work/compare"; rmdir "$work"' EXIT
sed '/^import Logging/d; /ocrLog/d' "$(dirname "$0")/../Bubilator88/Utilities/ScreenTextRecognizer.swift" > "$work/main.swift"
cat >> "$work/main.swift" <<'SWIFT'

for path in CommandLine.arguments.dropFirst() {
  let url = URL(fileURLWithPath: path)
  let data = try Data(contentsOf: url)
  guard let h = [200, 400].first(where: {
    data.starts(with: "P6\n640 \($0)\n255\n".utf8)
  }), data.count == 15 + 640 * h * 3 else {
    print("Expected a 640x200 or 640x400 P6 file with a plain LF header: \(path)")
    continue
  }
  for height in (h == 200 ? [400, 300, 200] : [400]) {
    var pixels = [UInt8]()
    pixels.reserveCapacity(640 * height * 4)
    for y in 0..<height {
      let row = 15 + (y * h / height) * 640 * 3
      for i in stride(from: row, to: row + 1920, by: 3) {
        pixels.append(contentsOf: [data[i], data[i+1], data[i+2], 255])
      }
    }
    let roi = (ProcessInfo.processInfo.environment["ROI"] ?? "0,0,640,400")
      .split(separator: ",").compactMap { Int($0) }
    precondition(roi.count == 4 && roi.allSatisfy { $0 >= 0 })
    let x = roi[0], w = roi[2]
    let top = roi[1] * height / 400
    let bottom = (roi[1] + roi[3]) * height / 400
    precondition(w > 0 && x + w <= 640 && top < bottom && bottom <= height)
    var crop = [UInt8]()
    for y in top..<bottom {
      let start = (640 * y + x) * 4
      crop.append(contentsOf: pixels[start..<(start + w * 4)])
    }
    print(url.lastPathComponent, height, roi)
    guard let lines = await ScreenTextRecognizer.recognize(pixelBuffer: crop, width: w, height: bottom - top) else {
      fatalError("Vision failed")
    }
    for line in lines {
      print(x + Int(line.rect.minX * CGFloat(w)), roi[1] + Int(line.rect.minY * CGFloat(roi[3])), line.text)
    }
  }
}
SWIFT
swiftc -O "$work/main.swift" -o "$work/compare"
"$work/compare" "$@"
