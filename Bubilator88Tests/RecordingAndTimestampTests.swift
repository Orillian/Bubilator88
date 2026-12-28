import Testing
import Foundation
import AVFoundation
@testable import Bubilator88

// MARK: - AudioRecorder.RecordingFormat invariants

/// These pin the rule "AAC is always written as stereo m4a" so accidental
/// regressions (e.g. re-enabling 8ch AAC, switching container to .caf)
/// fail loudly rather than producing unplayable files at runtime.
struct RecordingFormatTests {

  @Test("WAV uses .wav and supports 8ch separated mode")
  func wavInvariants() {
    #expect(AudioRecorder.RecordingFormat.wav.fileExtension == "wav")
    #expect(AudioRecorder.RecordingFormat.wav.supportsSeparated == true)
  }

  @Test("ALAC is packaged in .caf and supports 8ch separated mode")
  func alacInvariants() {
    // .caf is required because .m4a cannot reliably carry discrete
    // 8-channel layouts across decoders.
    #expect(AudioRecorder.RecordingFormat.alac.fileExtension == "caf")
    #expect(AudioRecorder.RecordingFormat.alac.supportsSeparated == true)
  }

  @Test("AAC is .m4a and rejects separated mode")
  func aacInvariants() {
    // AAC encoder cannot emit a discrete 8-channel bitstream, so the
    // recorder forces stereo for AAC. .m4a is fine for 2ch AAC.
    #expect(AudioRecorder.RecordingFormat.aac.fileExtension == "m4a")
    #expect(AudioRecorder.RecordingFormat.aac.supportsSeparated == false)
  }
}

// MARK: - Samples past full scale

/// The core hands over loud scenes past -1...1, which 16-bit files cannot hold.
/// The recorder turns such a file down as a whole instead of clipping it.
@MainActor
struct RecordingOvershootTests {
  /// Record what `feed` appends and read the final file back, interleaved.
  private func record(_ format: AudioRecorder.RecordingFormat,
                      separation: AudioRecorder.ChannelMode = .stereo,
                      _ feed: (AudioRecorder) -> Void) throws -> [Float] {
    let directory = FileManager.default.temporaryDirectory
      .appending(component: "overshoot-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: directory) }

    let recorder = AudioRecorder()
    try recorder.start(baseDirectory: directory, format: format,
                       separation: separation, baseName: "loud")
    feed(recorder)
    recorder.stop()
    recorder.waitForRewrites()

    let url = try #require(recorder.lastOutputURL)
    #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path)
      == [url.lastPathComponent])
    let file = try AVAudioFile(forReading: url, commonFormat: .pcmFormatFloat32, interleaved: true)
    #expect(file.fileFormat.settings[AVLinearPCMBitDepthKey] as? Int ?? 16 == 16)
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                               frameCapacity: AVAudioFrameCount(file.length)))
    try file.read(into: buffer)
    let samples = try #require(buffer.floatChannelData?[0])
    let count = Int(buffer.frameLength) * Int(buffer.format.channelCount)
    return Array(UnsafeBufferPointer(start: samples, count: count))
  }

  /// A stereo tone: the right channel is the left at a tenth of the level.
  private func tone(peak: Float, frames: Int) -> [Float] {
    (0..<frames).flatMap { i -> [Float] in
      let v = peak * sin(Float(i % 100) / 100 * 2 * .pi)
      return [v, v * 0.1]
    }
  }

  @Test("A loud recording keeps its waveform at a lower level",
        arguments: [AudioRecorder.RecordingFormat.wav, .alac])
  func loudRecordingIsScaled(format: AudioRecorder.RecordingFormat) throws {
    // Quiet, loud, quiet, in chunks that straddle the rewrite's own blocks.
    let source = tone(peak: 0.5, frames: 60_000) + tone(peak: 1.48, frames: 20_000)
      + tone(peak: 0.5, frames: 60_000)
    let result = try record(format) { recorder in
      for start in stride(from: 0, to: source.count, by: 1470) {
        recorder.appendStereo(Array(source[start..<min(start + 1470, source.count)]))
      }
    }
    #expect(result.count == source.count)
    let peak = try #require(source.map(abs).max())
    let worst = zip(result, source).map { abs($0 - $1 / peak) }.max()
    #expect(try #require(worst) < 3 / 32_768)
  }

  @Test("A recording within full scale keeps its level",
        arguments: [AudioRecorder.RecordingFormat.wav, .alac])
  func ordinaryRecordingIsUntouched(format: AudioRecorder.RecordingFormat) throws {
    let source = tone(peak: 0.99, frames: 10_000)
    let result = try record(format) { $0.appendStereo(source) }
    #expect(result.count == source.count)
    let worst = zip(result, source).map { abs($0 - $1) }.max()
    #expect(try #require(worst) < 1.5 / 32_768)
  }

  @Test("Separated stems share one gain and stay on their channels",
        arguments: [AudioRecorder.RecordingFormat.wav, .alac])
  func stemsStayBalanced(format: AudioRecorder.RecordingFormat) throws {
    let frames = 5000
    func stem(_ left: Float, _ right: Float) -> [Float] {
      (0..<frames).flatMap { _ in [left, right] }
    }
    let result = try record(format, separation: .separated) {
      $0.appendChannels(fm: stem(-1.6, 1.2), ssg: stem(0.8, 0.4),
                        adpcm: stem(0.2, -0.2), rhythm: stem(0.1, 0.6))
    }
    #expect(result.count == frames * 8)
    let expected: [Float] = [-1, 0.75, 0.5, 0.25, 0.125, -0.125, 0.0625, 0.375]
    for (i, value) in result.enumerated() {
      try #require(abs(value - expected[i % 8]) < 3 / 32_768)
    }
  }

  @Test("AAC holds samples past full scale by itself")
  func aacKeepsOvershoot() throws {
    let result = try record(.aac) { $0.appendStereo(tone(peak: 1.48, frames: 44_100)) }
    let middle = result[(result.count / 4)..<(result.count * 3 / 4)]
    #expect(abs(try #require(middle.map(abs).max()) - 1.48) < 0.02)
  }
}

// MARK: - VideoRecorder.RecordingFormat invariants

struct VideoRecordingFormatTests {

  @Test("proRes4444 is .mov / proRes4444 codec / intra-only (no compression settings)")
  func proRes4444Invariants() {
    // ProRes 4444 is required for pixel-art / wireframe content;
    // H.264's 4:2:0 chroma subsampling desaturates 1px colored lines.
    #expect(VideoRecorder.RecordingFormat.proRes4444.fileExtension == "mov")
    #expect(VideoRecorder.RecordingFormat.proRes4444.avFileType == .mov)
    #expect(VideoRecorder.RecordingFormat.proRes4444.videoCodec == .proRes4444)
    #expect(VideoRecorder.RecordingFormat.proRes4444.usesCompressionSettings == false)
  }

  @Test("h264Mp4 is .mp4 / H.264 codec / accepts compression settings")
  func h264Mp4Invariants() {
    #expect(VideoRecorder.RecordingFormat.h264Mp4.fileExtension == "mp4")
    #expect(VideoRecorder.RecordingFormat.h264Mp4.avFileType == .mp4)
    #expect(VideoRecorder.RecordingFormat.h264Mp4.videoCodec == .h264)
    #expect(VideoRecorder.RecordingFormat.h264Mp4.usesCompressionSettings == true)
  }
}

// MARK: - DateFormatter.stable — locale-safety regression guard

/// Screenshots, recordings and save-state labels embed timestamps. Without
/// pinning the locale to `en_US_POSIX`, the `yyyy` pattern resolves to
/// era years on Japanese calendar locales — "20260424" turns into
/// "00080424", which breaks file sorting and confuses users.
@MainActor
struct StableTimestampTests {

  /// Fixed reference point: 2026-04-24 12:34:56 UTC (Gregorian).
  private static let sampleDate: Date = {
    var comps = DateComponents()
    comps.calendar = Calendar(identifier: .gregorian)
    comps.timeZone = TimeZone(identifier: "UTC")
    comps.year = 2026; comps.month = 4; comps.day = 24
    comps.hour = 12; comps.minute = 34; comps.second = 56
    return comps.date!
  }()

  @Test("stable formatter emits Gregorian year even on Japanese calendar host")
  func stableIsCalendarIndependent() {
    let fmt = DateFormatter.stable(pattern: "yyyyMMdd-HHmmss")
    fmt.timeZone = TimeZone(identifier: "UTC")
    #expect(fmt.string(from: Self.sampleDate) == "20260424-123456")
  }

  @Test("dashed pattern used by AudioRecorder is also Gregorian")
  func stableAudioRecorderPattern() {
    let fmt = DateFormatter.stable(pattern: "yyyy-MM-dd-HHmmss")
    fmt.timeZone = TimeZone(identifier: "UTC")
    #expect(fmt.string(from: Self.sampleDate) == "2026-04-24-123456")
  }

  @Test("without POSIX locale the Japanese calendar would produce an era year")
  func naiveFormatterBreaksUnderJapaneseCalendar() {
    // This documents the bug we fixed: a bare DateFormatter with the
    // Japanese-calendar locale gives "0008" (Reiwa 8) instead of 2026.
    // If a future refactor drops the POSIX pin, the app-side timestamp
    // would collapse to this broken form.
    let naive = DateFormatter()
    naive.locale = Locale(identifier: "ja_JP@calendar=japanese")
    naive.timeZone = TimeZone(identifier: "UTC")
    naive.dateFormat = "yyyyMMdd-HHmmss"
    let output = naive.string(from: Self.sampleDate)
    #expect(!output.hasPrefix("2026"),
            "Reference behavior — naive formatter must diverge from Gregorian.")
  }
}
