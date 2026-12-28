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

/// The core hands over loud scenes past -1...1. The lossless files hold 16-bit
/// integers, where a value that wrapped round would be a loud click.
@MainActor
struct RecordingOvershootTests {
  @Test("Samples past full scale are limited, not wrapped",
        arguments: [AudioRecorder.RecordingFormat.wav, .alac])
  func overshootIsLimited(format: AudioRecorder.RecordingFormat) throws {
    let directory = FileManager.default.temporaryDirectory
      .appending(component: "overshoot-\(UUID().uuidString)")
    defer { try? FileManager.default.removeItem(at: directory) }

    let recorder = AudioRecorder()
    try recorder.start(baseDirectory: directory, format: format, separation: .stereo, baseName: "loud")
    let frames = 4096
    recorder.appendStereo((0..<frames).flatMap { _ -> [Float] in [1.5, -2.5] })
    recorder.stop()

    let file = try AVAudioFile(forReading: #require(recorder.lastOutputURL))
    let buffer = try #require(AVAudioPCMBuffer(pcmFormat: file.processingFormat,
                                               frameCapacity: AVAudioFrameCount(frames)))
    try file.read(into: buffer)
    let channels = try #require(buffer.floatChannelData)
    #expect(buffer.frameLength == AVAudioFrameCount(frames))
    for i in 0..<Int(buffer.frameLength) {
      try #require(channels[0][i] > 0.99)
      try #require(channels[1][i] < -0.99)
    }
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
