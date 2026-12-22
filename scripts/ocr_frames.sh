#!/bin/bash
# Run the app's translation recognizer against raw 640px P6 frames.
# Usage: scripts/ocr_frames.sh path/to/*.ppm > results.jsonl
# Set OCR_BASE_REV to run the original pre-translationLines recognizer from Git.
set -eu
root="$(dirname "$0")/../Bubilator88/Utilities"
work=$(mktemp -d)
trap 'rm -f "$work/old.swift" "$work/main.swift" "$work/check"; rmdir "$work"' EXIT
if [[ -n "${OCR_BASE_REV:-}" ]]; then
  git -C "$root" show "${OCR_BASE_REV}:Bubilator88/Utilities/ScreenTextRecognizer.swift" > "$work/old.swift"
  sed '/^import Logging/d; /ocrLog/d' "$work/old.swift" > "$work/main.swift"
  cat >> "$work/main.swift" <<'SWIFT'
func scanFrame(_ pixels: [UInt8]) async -> [ScreenTextLine]? {
  await ScreenTextRecognizer.recognize(pixelBuffer: pixels, width: 640, height: 400)
}
SWIFT
else
  sed '/^import Logging/d; /ocrLog/d' "$root/ScreenTextRecognizer.swift" > "$work/main.swift"
  cat "$root"/TranslationOCR*.swift >> "$work/main.swift"
  cat >> "$work/main.swift" <<'SWIFT'
let cache = ScreenTextRecognizer.CropCache()
func scanFrame(_ pixels: [UInt8]) async -> [ScreenTextLine]? {
  await ScreenTextRecognizer.translationLines(pixels, cache: cache)
}
SWIFT
fi
cat >> "$work/main.swift" <<'SWIFT'
for path in CommandLine.arguments.dropFirst() {
  let url = URL(fileURLWithPath: path)
  let data = try Data(contentsOf: url)
  let h = (data.count-15)/1920
  precondition([200, 400].contains(h) && data.starts(with: "P6\n640 \(h)\n255\n".utf8))
  var pixels = [UInt8]()
  for y in 0..<400 {
    let row = 15 + (y*h/400)*1920
    for i in stride(from: row, to: row+1920, by: 3) {
      pixels += [data[i], data[i+1], data[i+2], 255]
    }
  }
  let name = url.deletingPathExtension().lastPathComponent
  let start = Date()
  let lines = await scanFrame(pixels)!
  FileHandle.standardError.write(Data("\(name) \(Date().timeIntervalSince(start))s\n".utf8))
  for line in lines {
    let r = line.rect
    let record: [Any] = [name, r.minX*640, r.midY*400, r.width*640, r.height*400, line.text]
    print(String(data: try JSONSerialization.data(withJSONObject: record), encoding: .utf8)!)
  }
}
SWIFT
swiftc -O -swift-version 6 "$work/main.swift" -o "$work/check"
"$work/check" "$@"
