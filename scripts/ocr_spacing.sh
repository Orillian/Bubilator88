#!/bin/bash
# Compare word spacing and edge smoothing for doubled 8px glyphs.
set -eu
root="$(dirname "$0")/../Bubilator88/Utilities"
work=$(mktemp -d)
trap 'rm -f "$work/main.swift" "$work/check"; rmdir "$work"' EXIT
sed '/^import Logging/d; /ocrLog/d; s/private static func scale2x/static func scale2x/' "$root/ScreenTextRecognizer.swift" > "$work/main.swift"
cat "$root"/TranslationOCR*.swift >> "$work/main.swift"
sed -n '/^for path in CommandLine/,/^  let name =/p' "$(dirname "$0")/ocr_frames.sh" >> "$work/main.swift"
cat >> "$work/main.swift" <<'SWIFT'
  let b = ScreenTextRecognizer.binaryPixels(pixels)
  for r in ScreenTextRecognizer.labelRegions(pixels) where r.rect.height == 18 {
    let x = Int(r.rect.minX), y = Int(r.rect.minY), w = Int(r.rect.width)
    var results = [String]()
    for gap in [16, 8, 4, 0] {
      var cols = [Int]()
      for i in stride(from: x, to: x+w, by: 16) {
        let block = i..<min(x+w,i+16)
        let empty = (y..<y+18).allSatisfy { j in block.allSatisfy { b[(j*640+$0)*4] == 0 } }
        cols += block.prefix(empty ? gap : 16)
      }
      guard cols.count >= 16 else { continue }
      for smooth in [false,true] {
        let width = cols.count + 24
        var crop = [UInt8](repeating:0,count:width*42*4)
        for i in stride(from:3,to:crop.count,by:4) {crop[i]=255}
        for row in 0..<18 {
          for (k,col) in cols.enumerated() {
            let s=((y+row)*640+col)*4
            let d=((12+row)*width+12+k)*4
            crop[d]=b[s];crop[d+1]=b[s];crop[d+2]=b[s]
          }
        }
        if smooth {
          var small = [UInt8]()
          for row in 0..<21 {
            for col in 0..<width/2 {
              let i = (row*width+col)*8
              small += crop[i..<(i+4)]
            }
          }
          crop = ScreenTextRecognizer.scale2x(small,width:width/2,height:21)
        }
        results.append(await ScreenTextRecognizer.scanBinary(crop,width:width,height:42)!.map(\.text).joined(separator:"|"))
      }
    }
    print(name,x,y,results)
  }
}
SWIFT
swiftc -O "$work/main.swift" -o "$work/check"
"$work/check" "$@"
