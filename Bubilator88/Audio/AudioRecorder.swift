import AVFoundation
import Foundation
import Logging
import Synchronization

/// Multichannel audio recorder.
///
/// Two modes:
///   - `.separated`: 8-channel file. ch0/1 FM, ch2/3 SSG, ch4/5 ADPCM, ch6/7 Rhythm.
///                   **DAW import only** (Logic/Audacity); no media player plays
///                   it back correctly. AVAudioFile's WAV writer discards the
///                   discrete-8 `AVChannelLayoutKey` (`afinfo` reports "no channel
///                   layout"), so players guess a layout from the channel count:
///                   CoreAudio (QuickTime, afplay) takes ch0/ch1 and drops the
///                   other three stems entirely, while ffmpeg/ffplay assume 7.1
///                   and downmix all eight — ch3 (SSG-R) lands in LFE and is
///                   discarded, ch2 (SSG-L) collapses to centre mono, and the
///                   result sits 10–13 dB down. `.alac` is worse still: the ALAC encoder
///                   rewrites the layout to an explicit 7.1 tag, which scrambles
///                   which channels a downmix picks up.
///   - `.stereo`:    Standard 2-channel mix. Plays in any player.
///
/// AAC cannot encode discrete 8-channel layouts and is therefore always
/// written as stereo regardless of the requested mode.
///
/// Loud scenes go past full scale, which the 16-bit formats cut off. The
/// samples that did are kept aside, and once the session ends such a file is
/// rewritten just quiet enough to hold them. Other files are left as written.
///
/// Writes are offloaded to a serial dispatch queue so the audio drain path
/// is not blocked by disk I/O or encoder latency.
@MainActor
@Observable
final class AudioRecorder {

  /// `nonisolated` because it is a plain descriptor read from the write queue
  /// as well as the main actor; it would otherwise inherit the enclosing
  /// class's `@MainActor`.
  nonisolated enum RecordingFormat: String, CaseIterable, Identifiable {
    case wav, alac, aac

    var id: String { rawValue }

    var fileExtension: String {
      switch self {
      case .wav:  return "wav"
      case .alac: return "caf"
      case .aac:  return "m4a"
      }
    }

    var displayName: String {
      switch self {
      case .wav:  return "WAV"
      case .alac: return "Apple Lossless (ALAC)"
      case .aac:  return "AAC"
      }
    }

    /// Whether this format can encode the separated (8-channel) mode.
    /// AAC cannot; the encoder rejects discrete 8-channel layouts.
    var supportsSeparated: Bool {
      switch self {
      case .wav, .alac: return true
      case .aac:        return false
      }
    }

    /// Whether samples past full scale are cut off in the file. AAC keeps them.
    var clipsAtFullScale: Bool {
      switch self {
      case .wav, .alac: return true
      case .aac:        return false
      }
    }

    /// AVAudioFile writer settings for 44100 Hz.
    /// `layoutData` is required for channel counts > 2 — AVAudioFile
    /// rejects multichannel settings without an explicit channel layout.
    func settings(channels: UInt32, layoutData: Data?) -> [String: Any] {
      var base: [String: Any]
      switch self {
      case .wav:
        base = [
          AVFormatIDKey:               kAudioFormatLinearPCM,
          AVSampleRateKey:             44_100.0,
          AVNumberOfChannelsKey:       channels,
          AVLinearPCMBitDepthKey:      16,
          AVLinearPCMIsFloatKey:       false,
          AVLinearPCMIsBigEndianKey:   false,
          AVLinearPCMIsNonInterleaved: false,
        ]
      case .alac:
        base = [
          AVFormatIDKey:            kAudioFormatAppleLossless,
          AVSampleRateKey:          44_100.0,
          AVNumberOfChannelsKey:    channels,
          AVEncoderBitDepthHintKey: 16,
        ]
      case .aac:
        base = [
          AVFormatIDKey:         kAudioFormatMPEG4AAC,
          AVSampleRateKey:       44_100.0,
          AVNumberOfChannelsKey: channels,
          AVEncoderBitRateKey:   256_000,
        ]
      }
      if let layoutData {
        base[AVChannelLayoutKey] = layoutData
      }
      return base
    }
  }

  /// Channel layout mode selected at session start.
  enum ChannelMode: String, CaseIterable, Identifiable {
    case separated, stereo
    var id: String { rawValue }
  }

  private(set) var isRecording: Bool = false
  /// URL of the current (or most recent) session's file, for UI display.
  private(set) var lastOutputURL: URL?

  /// Mode of the *current or most recent* session. Audio-thread readable.
  @ObservationIgnored
  nonisolated(unsafe) private(set) var mode: ChannelMode = .stereo

  /// Format of the current or most recent session.
  @ObservationIgnored
  private var format: RecordingFormat = .wav

  /// Discrete 8-channel layout for separated mode.
  /// `kAudioChannelLayoutTag_DiscreteInOrder` carries the channel count in
  /// its low 16 bits.
  @ObservationIgnored
  nonisolated private static let discrete8Layout: AVAudioChannelLayout = {
    let tag = kAudioChannelLayoutTag_DiscreteInOrder | 8
    return AVAudioChannelLayout(layoutTag: tag)!
  }()

  /// `AudioChannelLayout` encoded as Data for AVChannelLayoutKey (separated mode).
  @ObservationIgnored
  nonisolated private static let discrete8LayoutData: Data = {
    // `AudioChannelLayout` declares one channel description, but a layout given
    // by its tag has none and is allocated without room for it.
    Data(bytes: discrete8Layout.layout,
         count: MemoryLayout<AudioChannelLayout>.offset(of: \.mChannelDescriptions)!)
  }()

  /// Build a Float32 interleaved AVAudioFormat with the requested channel count.
  /// The no-layout convenience initializer returns nil for channel counts > 2,
  /// so we always go through streamDescription + channelLayout.
  nonisolated private static func makeInputFormat(channels: UInt32) -> AVAudioFormat {
    let bytesPerFrame = UInt32(MemoryLayout<Float>.size) * channels
    var asbd = AudioStreamBasicDescription(
      mSampleRate:       44_100,
      mFormatID:         kAudioFormatLinearPCM,
      mFormatFlags:      kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
      mBytesPerPacket:   bytesPerFrame,
      mFramesPerPacket:  1,
      mBytesPerFrame:    bytesPerFrame,
      mChannelsPerFrame: channels,
      mBitsPerChannel:   32,
      mReserved:         0
    )
    let layout: AVAudioChannelLayout
    if channels == 8 {
      layout = discrete8Layout
    } else {
      layout = AVAudioChannelLayout(
        layoutTag: kAudioChannelLayoutTag_Stereo
      )!
    }
    return AVAudioFormat(streamDescription: &asbd, channelLayout: layout)!
  }

  /// Buffer format for the current session. Accessed from audio thread.
  @ObservationIgnored
  nonisolated(unsafe) private var inputFormat: AVAudioFormat =
    AudioRecorder.makeInputFormat(channels: 2)

  /// Access to `file` is serialized on writeQueue.
  @ObservationIgnored nonisolated(unsafe) private var file: AVAudioFile?

  /// A sample the file could not hold: its position among the interleaved
  /// samples, and its real value.
  nonisolated private struct Overshoot {
    let index: Int
    let value: Float
  }

  /// The overshoots of the current session, in file order. `nil` when the
  /// format keeps them itself. Serialized on writeQueue.
  @ObservationIgnored nonisolated(unsafe) private var overshoots: [Overshoot]?

  /// Interleaved samples in `file` so far. Serialized on writeQueue.
  @ObservationIgnored nonisolated(unsafe) private var samplesWritten = 0

  /// Serial queue for file writes; isolates audio drain path from I/O.
  @ObservationIgnored
  private let writeQueue = DispatchQueue(label: "com.bubilator88.audiorecorder",
                                         qos: .utility)

  /// Rewrites finished files. Separate from `writeQueue`, which `start()`
  /// waits on: a long file must not hold up the next recording.
  @ObservationIgnored
  private let rewriteQueue = DispatchQueue(label: "com.bubilator88.audiorecorder.rewrite",
                                           qos: .userInitiated)

  @ObservationIgnored
  nonisolated private static let logger = Logger(label: "App.AudioRecorder")

  /// Flag readable from the audio thread to avoid actor hops.
  ///
  /// `Atomic` rather than `nonisolated(unsafe) var`: this is written on the main
  /// actor by `start()`/`stop()` and read on the audio render thread, so it is
  /// genuine cross-thread mutable state. Relaxed ordering is enough — the flag
  /// only gates work that is itself serialized on `writeQueue`.
  @ObservationIgnored
  private let recordingFlag = Atomic<Bool>(false)

  /// Audio-thread readable "is a session running" flag.
  nonisolated var isRecordingFlag: Bool { recordingFlag.load(ordering: .relaxed) }

  /// Start a new recording session.
  /// - Parameters:
  ///   - baseDirectory: Parent directory where the file is created.
  ///   - format: Output format.
  ///   - separation: Channel mode. Forced to `.stereo` when the format
  ///     cannot carry separated audio (i.e. AAC).
  ///   - baseName: Base name for the file, typically the mounted disk's
  ///     file name (without extension). Sanitized for filesystem safety.
  func start(baseDirectory: URL,
             format: RecordingFormat,
             separation: ChannelMode,
             baseName: String) throws {
    guard !isRecording else { return }

    try FileManager.default.createDirectory(at: baseDirectory,
                                            withIntermediateDirectories: true)

    let effectiveMode: ChannelMode = format.supportsSeparated ? separation : .stereo
    let channels: UInt32 = (effectiveMode == .separated) ? 8 : 2
    let layoutData: Data? = (effectiveMode == .separated) ? Self.discrete8LayoutData : nil
    let newFormat = Self.makeInputFormat(channels: channels)

    let fmt = DateFormatter.stable(pattern: "yyyy-MM-dd-HHmmss")
    let sanitized = Self.sanitize(baseName)
    let fileName = "\(sanitized)-\(fmt.string(from: Date())).\(format.fileExtension)"
    let url = baseDirectory.appending(component: fileName)

    let settings = format.settings(channels: channels, layoutData: layoutData)
    let newFile = try AVAudioFile(forWriting: url,
                                  settings: settings,
                                  commonFormat: .pcmFormatFloat32,
                                  interleaved: true)

    writeQueue.sync {
      self.file = newFile
      self.inputFormat = newFormat
      self.overshoots = format.clipsAtFullScale ? [] : nil
      self.samplesWritten = 0
    }
    self.mode = effectiveMode
    self.format = format

    lastOutputURL = url
    isRecording = true
    recordingFlag.store(true, ordering: .relaxed)
  }

  /// Stop the current session and close the file, which is complete on return.
  /// If it has clipped samples, it is replaced by a rewritten one shortly after.
  func stop() {
    guard isRecording else { return }
    recordingFlag.store(false, ordering: .relaxed)
    isRecording = false
    let clipped = writeQueue.sync {
      self.file = nil
      defer { self.overshoots = nil }
      return self.overshoots ?? []
    }
    guard !clipped.isEmpty, let url = lastOutputURL else { return }
    let channels: UInt32 = (mode == .separated) ? 8 : 2
    rewriteQueue.async { [format] in
      do {
        try Self.rewrite(url, format: format, channels: channels, restoring: clipped)
      } catch {
        // The clipped file is still in place and playable.
        Self.logger.error("Could not restore clipped samples: \(error)")
      }
    }
  }

  /// Wait until every stopped session's file is final. For app termination.
  func waitForRewrites() {
    rewriteQueue.sync {}
  }

  // MARK: - Audio-thread tap entry points

  /// Append one chunk of per-channel samples (separated mode). Each
  /// parameter is interleaved stereo [L,R,L,R,...] of equal length.
  /// No-op when not recording in separated mode. Called from the audio
  /// drain path; I/O is offloaded to writeQueue.
  nonisolated func appendChannels(fm: [Float],
                                  ssg: [Float],
                                  adpcm: [Float],
                                  rhythm: [Float]) {
    guard isRecordingFlag, mode == .separated else { return }
    writeQueue.async { [self] in
      writeSeparated(fm: fm, ssg: ssg, adpcm: adpcm, rhythm: rhythm)
    }
  }

  /// Append one chunk of stereo samples [L,R,L,R,...] (stereo mode).
  /// No-op when not recording in stereo mode.
  nonisolated func appendStereo(_ samples: [Float]) {
    guard isRecordingFlag, mode == .stereo else { return }
    guard !samples.isEmpty else { return }
    // Copy now — the caller will clear its buffer after returning.
    let snapshot = samples
    writeQueue.async { [self] in
      writeStereo(snapshot)
    }
  }

  // MARK: - Serial-queue write helpers

  /// Compose an 8-channel interleaved frame buffer from four 2-channel
  /// sources. If sources differ in length (can happen briefly around
  /// configuration changes), the shortest is used so channels stay in sync.
  nonisolated private func writeSeparated(fm: [Float],
                                          ssg: [Float],
                                          adpcm: [Float],
                                          rhythm: [Float]) {
    guard let file else { return }
    let minPairs = min(fm.count, ssg.count, adpcm.count, rhythm.count) / 2
    guard minPairs > 0 else { return }

    let frameCount = AVAudioFrameCount(minPairs)
    guard let buffer = AVAudioPCMBuffer(pcmFormat: inputFormat,
                                        frameCapacity: frameCount) else { return }
    buffer.frameLength = frameCount
    guard let dst = buffer.floatChannelData?[0] else { return }

    var w = 0
    for i in 0..<minPairs {
      let s = i * 2
      dst[w + 0] = fm[s];      dst[w + 1] = fm[s + 1]
      dst[w + 2] = ssg[s];     dst[w + 3] = ssg[s + 1]
      dst[w + 4] = adpcm[s];   dst[w + 5] = adpcm[s + 1]
      dst[w + 6] = rhythm[s];  dst[w + 7] = rhythm[s + 1]
      w += 8
    }

    write(buffer, to: file)
  }

  nonisolated private func writeStereo(_ samples: [Float]) {
    guard let file else { return }
    let frames = samples.count / 2
    guard frames > 0 else { return }
    let frameCount = AVAudioFrameCount(frames)
    guard let buffer = AVAudioPCMBuffer(pcmFormat: inputFormat,
                                        frameCapacity: frameCount) else { return }
    buffer.frameLength = frameCount
    guard let dst = buffer.floatChannelData?[0] else { return }
    samples.withUnsafeBufferPointer { src in
      dst.update(from: src.baseAddress!, count: frames * 2)
    }
    write(buffer, to: file)
  }

  /// Write one interleaved buffer, noting the samples that will be clipped.
  nonisolated private func write(_ buffer: AVAudioPCMBuffer, to file: AVAudioFile) {
    guard (try? file.write(from: buffer)) != nil,
          let samples = buffer.floatChannelData?[0] else { return }
    let count = Int(buffer.frameLength) * Int(buffer.format.channelCount)
    if overshoots != nil {
      for i in 0..<count where abs(samples[i]) > 1 {
        overshoots?.append(Overshoot(index: samplesWritten + i, value: samples[i]))
      }
    }
    samplesWritten += count
  }

  // MARK: - Restoring clipped samples

  /// Replace the finished recording at `url` with one that holds `overshoots`
  /// at their real values, turned down as a whole so that the loudest of them
  /// just fits. All channels share the gain, which keeps separated stems in
  /// balance. The original stays in place until the new file is complete.
  nonisolated private static func rewrite(_ url: URL,
                                          format: RecordingFormat,
                                          channels: UInt32,
                                          restoring overshoots: [Overshoot]) throws {
    let peak = overshoots.reduce(Float(1)) { max($0, abs($1.value)) }
    let gain = (Float(Int16.max) / 32_768) / peak

    let directory = try FileManager.default.url(for: .itemReplacementDirectory,
                                                in: .userDomainMask,
                                                appropriateFor: url,
                                                create: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let scaled = directory.appending(component: url.lastPathComponent)
    try writeScaled(from: url, to: scaled, gain: gain,
                    format: format, channels: channels, restoring: overshoots)
    // Never swap in a file that came out shorter than the recording. An open
    // file's `length` leaves out what is still buffered, so compare them closed.
    guard try AVAudioFile(forReading: scaled).length == AVAudioFile(forReading: url).length else {
      throw CocoaError(.fileWriteUnknown)
    }
    _ = try FileManager.default.replaceItemAt(url, withItemAt: scaled)
  }

  /// The copying half of `rewrite`; both files are closed when it returns.
  nonisolated private static func writeScaled(from source: URL,
                                              to destination: URL,
                                              gain: Float,
                                              format: RecordingFormat,
                                              channels: UInt32,
                                              restoring overshoots: [Overshoot]) throws {
    let input = try AVAudioFile(forReading: source,
                                commonFormat: .pcmFormatFloat32,
                                interleaved: true)
    let output = try AVAudioFile(forWriting: destination,
                                 settings: format.settings(
                                   channels: channels,
                                   layoutData: channels == 8 ? discrete8LayoutData : nil),
                                 commonFormat: .pcmFormatFloat32,
                                 interleaved: true)
    let capacity: AVAudioFrameCount = 65_536
    guard let read = AVAudioPCMBuffer(pcmFormat: input.processingFormat, frameCapacity: capacity),
          let write = AVAudioPCMBuffer(pcmFormat: makeInputFormat(channels: channels),
                                       frameCapacity: capacity),
          let src = read.floatChannelData?[0],
          let dst = write.floatChannelData?[0] else {
      throw CocoaError(.fileReadCorruptFile)
    }

    var position = 0
    var next = 0
    while input.framePosition < input.length {
      try input.read(into: read)
      guard read.frameLength > 0 else { break }
      let count = Int(read.frameLength) * Int(channels)
      for i in 0..<count { dst[i] = src[i] * gain }
      while next < overshoots.count, overshoots[next].index < position + count {
        dst[overshoots[next].index - position] = overshoots[next].value * gain
        next += 1
      }
      write.frameLength = read.frameLength
      try output.write(from: write)
      position += count
    }
    guard next == overshoots.count else { throw CocoaError(.fileReadCorruptFile) }
  }

  /// Sanitize a string for use as a file-name component.
  static func sanitize(_ s: String) -> String {
    let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return "Bubilator88" }
    let bad = CharacterSet(charactersIn: "/\\:*?\"<>|")
      .union(.controlCharacters)
    let cleaned = trimmed.unicodeScalars.map {
      bad.contains($0) ? "_" : String($0)
    }.joined()
    return cleaned.isEmpty ? "Bubilator88" : cleaned
  }
}
