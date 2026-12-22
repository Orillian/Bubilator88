#!/bin/bash
# Usage: bash scripts/ocr_profile.sh image.ppm [image.ppm ...]
# Each process runs the same frames twice. Timings are monotonic milliseconds.
set -eu
root="$(dirname "$0")/../Bubilator88/Utilities"
work=$(mktemp -d)
trap 'rm -f "$work/main.swift" "$work/profile"; rmdir "$work"' EXIT
{
  cat <<'SWIFT'
import Foundation
nonisolated func now() -> Double {
  Double(DispatchTime.now().uptimeNanoseconds) / 1e6
}
nonisolated func mark(_ label: String, _ start: Double) {
  FileHandle.standardError.write(Data("\(label) \(String(format: "%.2f", now() - start)) ms\n".utf8))
}
SWIFT
  sed -e '/^import Logging/d' -e '/ocrLog/d' \
    -e '/let request = VNRecognizeTextRequest/i\
      let setup = now()
' -e '/try handler.perform/i\
        mark("  setup", setup)\
        let begin = now()
' -e '/try handler.perform/a\
        mark("  perform", begin)
' "$root/ScreenTextRecognizer.swift"
  sed -e '/return hit.lines/i\
        FileHandle.standardError.write(Data("  cache hit \\(crop.width)x\\(crop.height)\\n".utf8))
' -e '/let binary = binaryPixels/i\
    let frame = now()
' -e '/let labels = await readLabels/i\
    mark("full", frame)\
    let menus = now()
' -e '/let missed = missedLabels/i\
    mark("menu", menus)\
    let retry = now()
' -e '/return merged + recovered/i\
    mark("retry", retry)
' -e '/guard let image = createCGImage/i\
    let preprocess = now()
' -e '/return try? await recognizeText/i\
    mark("  preprocess \\(width)x\\(height)", preprocess)
' "$root"/TranslationOCR*.swift
  cat <<'SWIFT'
let cache = ScreenTextRecognizer.CropCache()
for path in CommandLine.arguments.dropFirst() {
  let url = URL(fileURLWithPath: path)
  let data = try Data(contentsOf: url)
  let h = (data.count - 15) / 1920
  precondition([200,400].contains(h) && data.starts(with: "P6\n640 \(h)\n255\n".utf8))
  var pixels = [UInt8]()
  for y in 0..<400 {
    let row = 15 + (y*h/400)*1920
    for i in stride(from: row, to: row+1920, by: 3) {
      pixels += [data[i], data[i+1], data[i+2], 255]
    }
  }
  let start = now()
  let lines = await ScreenTextRecognizer.translationLines(pixels, cache: cache)!
  mark("total \(url.lastPathComponent) \(lines.count) lines", start)
}
SWIFT
} > "$work/main.swift"
swiftc "${OPT:--O}" -swift-version 6 "$work/main.swift" -o "$work/profile"
for ((i=1; i<=${RUNS:-2}; i++)); do
  echo "Process $i" >&2
  "$work/profile" "$@" "$@" &
  pid=$!
  if [[ -n "${SAMPLE_FILE:-}" && $i == 1 ]]; then
    sleep 1
    if kill -0 "$pid" 2>/dev/null; then
      sample "$pid" 3 10 -file "$SAMPLE_FILE" || true
    fi
  fi
  wait "$pid"
done
