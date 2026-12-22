"""Compare Vision preprocessing on 640px P6 captures. Run with a directory and mode names."""
import subprocess
import sys
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


def compile_runner(work):
    source = (ROOT / 'Bubilator88/Utilities/ScreenTextRecognizer.swift').read_text()
    source = '\n'.join(line for line in source.splitlines()
                       if 'ocrLog' not in line and line != 'import Logging')
    start = source.index('    let s2 =')
    end = source.index('    invertAndSharpen', start)
    source = source[:start] + '''
    var s4: [UInt8]
    if mode.contains("nearest") || mode.contains("linear") {
      guard let image = createCGImage(from: pixelBuffer, width: width, height: height) else { return nil }
      s4 = [UInt8](repeating: 0, count: width * height * 64)
      s4.withUnsafeMutableBytes { raw in
        let ctx = CGContext(data: raw.baseAddress, width: width*4, height: height*4,
          bitsPerComponent: 8, bytesPerRow: width*16, space: CGColorSpaceCreateDeviceRGB(),
          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.interpolationQuality = mode.contains("nearest") ? .none : .low
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width*4, height: height*4))
      }
    } else {
      let s2 = scale2x(pixelBuffer, width: width, height: height)
      s4 = scale2x(s2, width: width * 2, height: height * 2)
    }
''' + source[end:]
    source = source.replace('sharpenAmount: 0.5', 'sharpenAmount: strength')
    source = source.replace('usesLanguageCorrection = true', 'usesLanguageCorrection = !mode.contains("off")')
    source += '''
let mode = CommandLine.arguments[1]
let strength: Float = mode.contains("soft") ? 0 : mode.contains("strong") ? 1 : 0.5
for path in CommandLine.arguments.dropFirst(2) {
  let url = URL(fileURLWithPath: path)
  let data = try Data(contentsOf: url)
  guard let h = [200,400].first(where: { data.starts(with: "P6\\n640 \\($0)\\n255\\n".utf8) }),
        data.count == 15 + 640*h*3 else { fatalError(path) }
  var pixels = [UInt8]()
  for y in 0..<400 {
    let row = 15 + (y*h/400)*1920
    for i in stride(from: row, to: row+1920, by: 3) {
      let r = data[i], g = data[i+1], b = data[i+2]
      if mode.contains("gray") || mode.contains("binary") {
        let l = (Int(r)*77 + Int(g)*150 + Int(b)*29)/256
        let v = UInt8(mode.contains("binary") ? (l >= 128 ? 255 : 0) : l)
        pixels += [v,v,v,255]
      } else {
        pixels += [r,g,b,255]
      }
    }
  }
  let name = url.deletingPathExtension().lastPathComponent
  func scan(_ left: Int, _ top: Int, _ width: Int, _ height: Int, _ pad: Int) async {
    let w = width + 2*pad, h = height + 2*pad
    var input = [UInt8](repeating: 0, count: w*h*4)
    for i in stride(from: 3, to: input.count, by: 4) { input[i] = 255 }
    for y in 0..<height {
      let start = ((y+top)*640 + left)*4
      let dest = ((y+pad)*w + pad)*4
      input.replaceSubrange(dest..<(dest+width*4), with: pixels[start..<(start+width*4)])
    }
    let lines = await ScreenTextRecognizer.recognize(pixelBuffer: input, width: w, height: h)!
    for line in lines {
      let r = line.rect
      let x = CGFloat(left-pad) + r.minX*CGFloat(w)
      let y = CGFloat(top-pad) + r.midY*CGFloat(h)
      let record: [Any] = [name, x, y, r.width*CGFloat(w), r.height*CGFloat(h), line.text]
      print(String(data: try! JSONSerialization.data(withJSONObject: record), encoding: .utf8)!)
    }
  }
  if mode.contains("rows") {
    // Find horizontal bands of transitions, ignoring constant vertical borders.
    let width = mode.contains("side") ? 160 : 640
    for left in stride(from: 0, to: 640, by: width) {
      var start = 0
      for y in 0...400 {
        var changes = 0
        if y < 400 {
          let inset = width == 640 ? 0 : 24
          for x in (left+inset+1)..<(left+width-inset) {
            let i = (640*y+x)*4
            if (0..<3).contains(where: { pixels[i+$0] != pixels[i+$0-4] }) { changes += 1 }
          }
        }
        if changes <= (width == 640 ? 12 : 0) {
          if (10...36).contains(y-start) {
            let margin = width == 640 ? 0 : 24
            await scan(left+margin, start, width-2*margin, y-start, 12)
          }
          start = y+1
        }
      }
    }
  } else {
    await scan(0, 0, 640, 400, 0)
  }
}
'''
    path = work / 'main.swift'
    path.write_text(source)
    subprocess.run(['swiftc', '-O', path, '-o', work / 'runner'], check=True)


def run(folder, modes):
    files = sorted(folder.glob('*.ppm'))
    assert files
    with tempfile.TemporaryDirectory() as tmp:
        work = Path(tmp)
        compile_runner(work)
        for mode in modes:
            with open(mode + '.jsonl', 'w') as out:
                subprocess.run([work / 'runner', mode, *files], stdout=out, check=True)
            print(mode, 'done', flush=True)


if __name__ == '__main__':
    run(Path(sys.argv[1]), sys.argv[2:])
