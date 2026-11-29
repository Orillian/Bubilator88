// Standalone check for Bubilator88/Rendering/InstantReplayRecorder.swift: feeds
// synthetic frames and audio (a 55.4 Hz machine), saves clips and prints
// each file's duration, per-track frame rate and size, plus the emulation
// thread's cost per frame at real-time pace. Needs no app build or BIOS.
//
//   d=$(mktemp -d)
//   sed 's/^import Logging$//' Bubilator88/Rendering/InstantReplayRecorder.swift > "$d/InstantReplayRecorder.swift"
//   cp scripts/instant_replay_check.swift "$d/main.swift"   # top-level code needs main.swift
//   swiftc -O -swift-version 5 -o "$d/hltest" "$d/main.swift" "$d/InstantReplayRecorder.swift"
//   "$d/hltest" "$d"
//
// Expected: empty/disabled saves fail with `empty`; short ≈ 5.4 s; full30 and
// full60 are 30–31 s and 60–61 s (trimmed a GOP at a time); twice.mp4 and
// twice-2.mp4 both ≈ 60 s; shrunk ≈ 30 s; paced keeps every
// frame (fps ≈ 55.4). The unpaced runs feed faster than the encoder, so their
// frame rate is low by design (frames beyond the in-flight cap are dropped).

import Foundation
import AVFoundation
setvbuf(stdout, nil, _IONBF, 0)

struct Logger { init(label: String) {}; func error(_ m: @autoclosure () -> String) { print("ERR", m()) } }

let r = InstantReplayRecorder()
r.configure(enabled: true, durationSeconds: 30)
var frame = [UInt8](repeating: 0, count: 640*400*4)
// 55.4 Hz machine: 796 samples per frame, sliced into 4 drains.
let perFrame = 796
@MainActor func run(frames: Int, open: Bool, colorBase: Int) {
  for i in 0..<frames {
    for s in 0..<4 {
      r.beginTick(open: open)
      let n = perFrame/4 + (s == 0 ? perFrame % 4 : 0)
      var a = [Float](repeating: 0, count: n*2)
      for k in 0..<n { a[2*k] = sin(Float(k)) * 0.1 }
      r.appendAudio(a)
    }
    let v = UInt8((i + colorBase) % 256)
    for p in stride(from: 0, to: frame.count, by: 4) { frame[p] = v; frame[p+1] = 255 &- v; frame[p+2] = 128 }
    r.appendFrame(frame, width: 640, height: 400)
    if i % 200 == 0 { usleep(2000) }
  }
}
@MainActor func save(_ name: String) {
  let dir = URL(fileURLWithPath: CommandLine.arguments[1])
  let stem = (name as NSString).deletingPathExtension
  let sem = DispatchSemaphore(value: 0)
  r.save(in: dir, stem: stem) { res in
    switch res {
    case .success(let u):
      Task {
        let asset = AVURLAsset(url: u)
        let d = try await asset.load(.duration)
        let tracks = try await asset.load(.tracks)
        var desc = ""
        for t in tracks { let tr = try await t.load(.timeRange); let fps = try await t.load(.nominalFrameRate); desc += " \(t.mediaType.rawValue):\(String(format: "%.2f", tr.duration.seconds))s fps=\(fps)" }
        let size = (try? FileManager.default.attributesOfItem(atPath: u.path)[.size] as? Int) ?? 0
        print(u.lastPathComponent, String(format: "%.2f", d.seconds), desc, "bytes=\(size)")
        sem.signal()
      }
    case .failure(let e): print(name, "FAIL", e); sem.signal()
    }
  }
  while sem.wait(timeout: .now() + 0.01) == .timedOut { RunLoop.main.run(until: Date() + 0.01) }
}
MainActor.assumeIsolated {
save("empty.mp4")
run(frames: 300, open: true, colorBase: 0)   // ~5.4 s
usleep(300_000); save("short.mp4")
run(frames: 600, open: false, colorBase: 0)  // fast-forward: ignored
run(frames: 3000, open: true, colorBase: 50) // ~54 s more
usleep(300_000); save("full30.mp4")
r.configure(enabled: true, durationSeconds: 60)
run(frames: 3000, open: true, colorBase: 90)
usleep(300_000); save("full60.mp4")
// Same name twice in a row: the second must not touch the first.
save("twice.mp4"); save("twice.mp4")
// Shortened while "paused" (no frames since): the clip follows the new length.
r.configure(enabled: true, durationSeconds: 30)
save("shrunk.mp4")
r.configure(enabled: false, durationSeconds: 60)
r.beginTick(open: true)
save("disabled.mp4")
r.configure(enabled: true, durationSeconds: 30)
var cost = 0.0
for i in 0..<600 {
  let t0 = Date()
  for _ in 0..<4 { r.beginTick(open: true); r.appendAudio([Float](repeating: 0, count: 199*2)) }
  let t1 = Date()
  frame[0] = UInt8(i % 256)   // forces the copy-on-write a render would
  r.appendFrame(frame, width: 640, height: 400)
  cost += Date().timeIntervalSince(t1)
  for p in stride(from: 4, to: frame.count, by: 4) { frame[p] = UInt8(i % 256) }
  let el = Date().timeIntervalSince(t0); if el < 0.018 { usleep(UInt32((0.018 - el) * 1e6)) }
}
print(String(format: "appendFrame avg %.3f ms", cost / 600 * 1000))
usleep(300_000); save("paced.mp4")
}
