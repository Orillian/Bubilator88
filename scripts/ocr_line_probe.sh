#!/bin/bash
# Compare touching rows. Arguments: PPM, display top, row height, row count.
set -eu
root="$(dirname "$0")/../Bubilator88/Utilities"
work=$(mktemp -d)
trap 'rm -f "$work/main.swift" "$work/check"; rmdir "$work"' EXIT
sed '/^import Logging/d; /ocrLog/d' "$root/ScreenTextRecognizer.swift" > "$work/main.swift"
cat "$root"/TranslationOCR*.swift >> "$work/main.swift"
sed -n '/^for path in CommandLine/,/^  let name =/{ /^  let name =/!p; }' "$(dirname "$0")/ocr_frames.sh" >> "$work/main.swift"
cat >> "$work/main.swift" <<'SWIFT'
  let env = ProcessInfo.processInfo.environment
  let top = Int(env["TOP"]!)!, pitch = Int(env["PITCH"]!)!, count = Int(env["ROWS"]!)!
  precondition(top >= 0 && pitch > 0 && count > 0 && top+pitch*count <= 400)
  let binary = ScreenTextRecognizer.binaryPixels(pixels)
  for n in 0..<count {
    for (step,scale) in [(1,1),(1,2),(2,2),(2,1)] {
      let width = 640/step + 32
      let height = pitch/scale + 32
      var crop = [UInt8](repeating:0,count:width*height*4)
      for i in stride(from:3,to:crop.count,by:4) { crop[i]=255 }
      for y in 0..<(height-32) {
        for x in 0..<(width-32) {
          let s = ((top+n*pitch+y*scale)*640+x*step)*4
          let d = ((16+y)*width+16+x)*4
          for c in 0..<3 {crop[d+c]=binary[s+c]}
        }
      }
      let lines = await ScreenTextRecognizer.scanBinary(crop,width:width,height:height)!
      print(n+1,width-32,height-32,lines.sorted{$0.rect.minX<$1.rect.minX}.map(\.text).joined(separator:"|"))
    }
  }
}
SWIFT
swiftc -O "$work/main.swift" -o "$work/check"
TOP="$2" PITCH="$3" ROWS="$4" "$work/check" "$1"
