import Accelerate
import AVFoundation
import CoreMedia
import CoreVideo
import Foundation
import Logging
import Synchronization
import VideoToolbox

nonisolated private let replayLog = Logger(label: "App.InstantReplay")

/// Always-on recorder that keeps the last few seconds of play in memory, so a
/// good moment can be saved after it happened.
///
/// Frames are encoded as they arrive with the hardware H.264 encoder and kept
/// compressed in a ring that is trimmed a whole GOP at a time, so the oldest
/// sample is always a keyframe. Audio stays as PCM in a parallel ring and is
/// encoded to AAC only when a clip is saved. Saving copies the ring into a
/// new `.mp4` (video passthrough) without stopping the ring.
///
/// Both rings share one timeline measured in audio samples at 44.1 kHz: each
/// frame's presentation time is the audio position at which the frame began.
/// The machine does not run at exactly 60 Hz (the frame rate follows the
/// monitor and CRTC settings), so a fixed 1/60 s per frame would drift away
/// from the sound over a minute.
///
/// Unlike `VideoRecorder`, this never locks the emulation speed or turns
/// rewind off. Instead, the emulation loop opens the feed only on ticks that
/// run in real time (`beginTick(open:)`); fast-forward and rewind ticks feed
/// nothing, and the clip simply cuts across them.
///
/// **Threads.** `beginTick`, `appendAudio` and `appendFrame` run on the
/// emulation thread, which owns the encoder session and the timeline.
/// `configure` and `save` are called from the main thread. The rings are
/// guarded by `lock`; the encoder's output handler runs on a VideoToolbox
/// thread.
nonisolated final class InstantReplayRecorder: @unchecked Sendable {

  /// Clip lengths offered in Settings, in seconds.
  static let durationChoices = [30, 60]

  enum SaveError: Error {
    /// Nothing has been buffered yet (the feature was just enabled, or the
    /// machine has not run in real time since).
    case empty
    case writerFailed(Error?)
  }

  private static let width = 640
  private static let height = 400
  private static let sampleRate: Int32 = 44_100
  /// One 60 Hz frame of audio, used when a frame arrives with no new samples.
  private static let nominalFrameSamples = 735
  /// Encoded frames allowed in flight before new frames are dropped, so a
  /// stalled encoder can never back up into the emulation thread.
  private static let maxPendingFrames = 8

  // MARK: Main-thread controls (read anywhere)

  private let enabledFlag = Atomic<Bool>(false)
  private let durationSeconds = Atomic<Int>(60)

  /// Whether the ring is being filled.
  var isEnabled: Bool { enabledFlag.load(ordering: .relaxed) }

  /// Called when the encoder cannot be created, or stops accepting frames
  /// (for example after sleep), on the emulation thread or an encoder
  /// thread. The recorder has already turned itself off and dropped the
  /// buffer; the owner should turn the setting off too and tell the user, or
  /// the feature looks on but records nothing.
  var onEncoderFailure: (@Sendable () -> Void)?

  /// Apply the settings. Turning the recorder off frees the buffered clip at
  /// once; the encoder itself is released by the next `beginTick`, which the
  /// owner can call right away under the emulation queue rather than wait
  /// for the machine to run.
  func configure(enabled: Bool, durationSeconds seconds: Int) {
    durationSeconds.store(max(1, seconds), ordering: .relaxed)
    enabledFlag.store(enabled, ordering: .relaxed)
    if !enabled {
      // After the flag: an append that takes the lock later sees it down,
      // so nothing lands in the ring once it is cleared.
      lock.withLock { ring.reset(generation: ring.generation &+ 1) }
    }
  }

  // MARK: Emulation-thread state

  private var session: VTCompressionSession?
  /// True while the current tick may feed the rings.
  private var feedOpen = false
  /// Audio samples fed since the session started: the shared timeline.
  private var timeline: Int64 = 0
  /// Timeline position at the end of the previous frame, i.e. the start of
  /// the frame now being drawn.
  private var frameStart: Int64 = 0
  /// Frames handed to the encoder and not yet returned. One per session, so
  /// a new session never inherits a count from the old one.
  private var pendingFrames = PendingFrames()

  private final class PendingFrames: Sendable {
    let count = Atomic<Int>(0)
    /// Set by the first encode failure, so the session reports it once.
    let failed = Atomic<Bool>(false)
  }

  /// Releases one frame's slot in `PendingFrames` exactly once, whichever
  /// of the failure path or the encoder callback gets there first.
  private final class FrameSlot: Sendable {
    private let pending: PendingFrames
    private let released = Atomic<Bool>(false)
    init(_ pending: PendingFrames) {
      self.pending = pending
      pending.count.add(1, ordering: .relaxed)
    }
    func release() {
      if !released.exchange(true, ordering: .relaxed) {
        pending.count.subtract(1, ordering: .relaxed)
      }
    }
  }

  private let encodeQueue = DispatchQueue(
    label: "com.bubilator88.instantreplay.encode", qos: .utility
  )
  private let saveQueue = DispatchQueue(
    label: "com.bubilator88.instantreplay.save", qos: .utility
  )

  // MARK: Rings (guarded by `lock`)

  private struct VideoSample {
    let buffer: CMSampleBuffer
    let pts: Int64
    let isKeyframe: Bool
  }

  private struct AudioChunk {
    let start: Int64
    /// Interleaved stereo Float32.
    let samples: [Float]
    var end: Int64 { start + Int64(samples.count / 2) }
  }

  private struct Ring {
    /// Bumped whenever the ring is discarded, so encoder output still in
    /// flight from an older session is dropped instead of mixed in.
    var generation = 0
    var video: [VideoSample] = []
    var audio: [AudioChunk] = []
    var formatDescription: CMFormatDescription?

    mutating func reset(generation: Int) {
      self.generation = generation
      video.removeAll(keepingCapacity: true)
      audio.removeAll(keepingCapacity: true)
      formatDescription = nil
    }

    /// Append an encoded frame, then drop whole GOPs from the front while
    /// the remainder still covers `limit` samples.
    mutating func appendVideo(_ sample: VideoSample, limit: Int64) {
      if video.isEmpty && !sample.isKeyframe { return }
      video.append(sample)
      while let next = video.indices.dropFirst().first(where: { video[$0].isKeyframe }),
            video[next].pts <= sample.pts - limit {
        video.removeFirst(next)
      }
      trimAudio(before: video[0].pts)
    }

    /// Append PCM, dropping what the video ring no longer covers. With no
    /// video yet (the first frames are still in the encoder) the audio is
    /// capped on its own.
    mutating func appendAudio(_ chunk: AudioChunk, limit: Int64) {
      audio.append(chunk)
      trimAudio(before: video.first?.pts ?? (chunk.end - limit))
      if let first = audio.first, chunk.end - first.start > limit * 2 {
        trimAudio(before: chunk.end - limit)
      }
    }

    private mutating func trimAudio(before position: Int64) {
      let drop = audio.prefix(while: { $0.end <= position }).count
      if drop > 0 { audio.removeFirst(drop) }
    }
  }

  private let lock = NSLock()
  private var ring = Ring()

  // MARK: - Emulation-thread taps

  /// Called once per emulation tick, before the machine runs. `open` is true
  /// for ticks that run in real time; the feed stays shut on fast-forward
  /// and rewind ticks so their audio and frames never reach the clip.
  func beginTick(open: Bool) {
    if feedOpen && !open {
      discardPartialFrame()
    }
    let enabled = isEnabled
    if enabled && session == nil {
      startSession()
    } else if !enabled && session != nil {
      stopSession()
    }
    feedOpen = open && session != nil
  }

  /// Interleaved stereo Float32 at 44.1 kHz, from the audio drain.
  func appendAudio(_ samples: [Float]) {
    guard feedOpen, samples.count >= 2 else { return }
    let chunk = AudioChunk(start: timeline, samples: samples)
    timeline = chunk.end
    let limit = bufferLimit
    lock.withLock {
      guard isEnabled else { return }
      ring.appendAudio(chunk, limit: limit)
    }
  }

  /// A finished 640×400 RGBA frame.
  func appendFrame(_ rgba: [UInt8], width: Int, height: Int) {
    guard feedOpen, let session,
          width == Self.width, height == Self.height,
          rgba.count >= width * height * 4 else { return }

    // A frame with no sound behind it (none was produced) still needs time
    // on the timeline; give it silence so the two rings stay aligned.
    if timeline == frameStart {
      appendAudio([Float](repeating: 0, count: Self.nominalFrameSamples * 2))
    }
    let pts = frameStart
    let duration = timeline - frameStart
    frameStart = timeline

    guard pendingFrames.count.load(ordering: .relaxed) < Self.maxPendingFrames else { return }
    let slot = FrameSlot(pendingFrames)
    let generation = lock.withLock { ring.generation }
    let box = SessionBox(session: session)
    let pending = pendingFrames
    // The conversion runs on the encode queue, so the emulation thread only
    // pays for the array copy its next render forces.
    encodeQueue.async { [self] in
      guard let pool = VTCompressionSessionGetPixelBufferPool(box.session),
            let pixelBuffer = Self.makeBGRA(from: rgba, pool: pool) else {
        slot.release()
        encodeFailed(pending, generation: generation, status: nil)
        return
      }
      let status = VTCompressionSessionEncodeFrame(
        box.session,
        imageBuffer: pixelBuffer,
        presentationTimeStamp: CMTime(value: pts, timescale: Self.sampleRate),
        duration: CMTime(value: duration, timescale: Self.sampleRate),
        frameProperties: nil,
        infoFlagsOut: nil
      ) { [self] status, _, sampleBuffer in
        slot.release()
        guard status == noErr else {
          encodeFailed(pending, generation: generation, status: status)
          return
        }
        // A dropped frame (no buffer, no error) is not a failure.
        guard let sampleBuffer else { return }
        receive(sampleBuffer, pts: pts, generation: generation)
      }
      if status != noErr {
        slot.release()
        encodeFailed(pending, generation: generation, status: status)
      }
    }
  }

  // MARK: - Saving

  /// Write the buffered clip as H.264 + AAC to `<stem>.mp4` in `directory`,
  /// or `<stem>-2.mp4` and so on if that exists. Runs off the calling thread;
  /// `completion` is called on the main thread.
  ///
  /// The name is picked on the serial save queue, right before writing, so
  /// two saves in the same second can never pick the same file — and a
  /// failed save only ever removes the file it created itself.
  func save(in directory: URL, stem: String,
            completion: @escaping @MainActor @Sendable (Result<URL, Error>) -> Void) {
    saveQueue.async { [self] in
      var url = directory.appending(component: "\(stem).mp4")
      var suffix = 2
      while FileManager.default.fileExists(atPath: url.path) {
        url = directory.appending(component: "\(stem)-\(suffix).mp4")
        suffix += 1
      }
      let result: Result<URL, Error>
      do {
        try writeClip(to: url)
        result = .success(url)
      } catch SaveError.empty {
        result = .failure(SaveError.empty)
      } catch {
        replayLog.error("Instant replay save failed: \(error)")
        try? FileManager.default.removeItem(at: url)
        result = .failure(error)
      }
      DispatchQueue.main.async { completion(result) }
    }
  }

  // MARK: - Private

  /// The requested clip length on the timeline. The video ring keeps at
  /// least this much, plus up to one GOP, since it is trimmed a GOP at a time.
  private var bufferLimit: Int64 {
    Int64(durationSeconds.load(ordering: .relaxed)) * Int64(Self.sampleRate)
  }

  private func receive(_ sampleBuffer: CMSampleBuffer, pts: Int64, generation: Int) {
    let notSync = (CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false)
      as? [[CFString: Any]])?.first?[kCMSampleAttachmentKey_NotSync] as? Bool ?? false
    let sample = VideoSample(buffer: sampleBuffer, pts: pts, isKeyframe: !notSync)
    let limit = bufferLimit
    lock.withLock {
      guard isEnabled, ring.generation == generation else { return }
      if ring.formatDescription == nil {
        ring.formatDescription = CMSampleBufferGetFormatDescription(sampleBuffer)
      }
      ring.appendVideo(sample, limit: limit)
    }
  }

  private func startSession() {
    var newSession: VTCompressionSession?
    let sourceAttributes: [CFString: Any] = [
      kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_32BGRA,
      kCVPixelBufferWidthKey: Self.width,
      kCVPixelBufferHeightKey: Self.height,
      kCVPixelBufferIOSurfacePropertiesKey: [:] as CFDictionary,
    ]
    let status = VTCompressionSessionCreate(
      allocator: kCFAllocatorDefault,
      width: Int32(Self.width), height: Int32(Self.height),
      codecType: kCMVideoCodecType_H264,
      encoderSpecification: nil,
      imageBufferAttributes: sourceAttributes as CFDictionary,
      compressedDataAllocator: nil,
      outputCallback: nil, refcon: nil,
      compressionSessionOut: &newSession
    )
    guard status == noErr, let newSession else {
      replayLog.error("VTCompressionSessionCreate failed: \(status)")
      // Stay off rather than retrying every tick.
      turnOffAfterFailure()
      return
    }
    let properties: [CFString: Any] = [
      kVTCompressionPropertyKey_RealTime: kCFBooleanTrue!,
      kVTCompressionPropertyKey_ProfileLevel: kVTProfileLevel_H264_High_AutoLevel,
      // No B-frames: decode order equals presentation order, so the ring can
      // be cut at any keyframe and retimed sample by sample.
      kVTCompressionPropertyKey_AllowFrameReordering: kCFBooleanFalse!,
      kVTCompressionPropertyKey_MaxKeyFrameIntervalDuration: 1.0,
      kVTCompressionPropertyKey_MaxKeyFrameInterval: 60,
      kVTCompressionPropertyKey_ExpectedFrameRate: 60,
      kVTCompressionPropertyKey_AverageBitRate: 6_000_000,
      // Same tags as `VideoRecorder`, so players do not decode as Rec.601.
      kVTCompressionPropertyKey_ColorPrimaries: kCVImageBufferColorPrimaries_ITU_R_709_2,
      kVTCompressionPropertyKey_TransferFunction: kCVImageBufferTransferFunction_ITU_R_709_2,
      kVTCompressionPropertyKey_YCbCrMatrix: kCVImageBufferYCbCrMatrix_ITU_R_709_2,
    ]
    VTSessionSetProperties(newSession, propertyDictionary: properties as CFDictionary)
    VTCompressionSessionPrepareToEncodeFrames(newSession)

    lock.withLock { ring.reset(generation: ring.generation &+ 1) }
    timeline = 0
    frameStart = 0
    pendingFrames = PendingFrames()
    session = newSession
  }

  /// An encode on the current session failed. The session is not retried:
  /// the recorder turns off, and the next `beginTick` releases it. Failures
  /// from a session or buffer that was already discarded are ignored.
  private func encodeFailed(_ pending: PendingFrames, generation: Int, status: OSStatus?) {
    guard lock.withLock({ ring.generation == generation }),
          !pending.failed.exchange(true, ordering: .relaxed) else { return }
    replayLog.error("Instant replay encode failed: \(status.map(String.init) ?? "no pixel buffer")")
    turnOffAfterFailure()
  }

  /// Turn off and drop the buffer, so a save cannot write a stale clip as if
  /// it were recent, then tell the owner.
  private func turnOffAfterFailure() {
    enabledFlag.store(false, ordering: .relaxed)
    lock.withLock { ring.reset(generation: ring.generation &+ 1) }
    onEncoderFailure?()
  }

  /// The feed shut partway through a frame (fast-forward or rewind began
  /// mid-frame). That frame is never encoded, so drop the audio fed for it
  /// and rewind the timeline; otherwise the next frame would start early by
  /// that much against its own sound.
  private func discardPartialFrame() {
    guard timeline > frameStart else { return }
    let start = frameStart
    lock.withLock {
      while let last = ring.audio.last, last.start >= start {
        ring.audio.removeLast()
      }
    }
    timeline = frameStart
  }

  private func stopSession() {
    guard let session else { return }
    self.session = nil
    feedOpen = false
    // After the frames already queued, so none is encoded on a dead session.
    let box = SessionBox(session: session)
    encodeQueue.async {
      VTCompressionSessionCompleteFrames(box.session, untilPresentationTimeStamp: .invalid)
      VTCompressionSessionInvalidate(box.session)
    }
  }

  private struct SessionBox: @unchecked Sendable { let session: VTCompressionSession }

  /// Convert RGBA to opaque BGRA in one vImage pass. The display path may
  /// tag text pixels in the alpha byte, so alpha is forced to 255.
  private static func makeBGRA(from rgba: [UInt8], pool: CVPixelBufferPool) -> CVPixelBuffer? {
    var out: CVPixelBuffer?
    guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &out) == kCVReturnSuccess,
          let pixelBuffer = out else { return nil }
    CVBufferSetAttachment(pixelBuffer, kCVImageBufferColorPrimariesKey,
                          kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
    CVBufferSetAttachment(pixelBuffer, kCVImageBufferTransferFunctionKey,
                          kCVImageBufferTransferFunction_ITU_R_709_2, .shouldPropagate)
    CVBufferSetAttachment(pixelBuffer, kCVImageBufferYCbCrMatrixKey,
                          kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)

    CVPixelBufferLockBaseAddress(pixelBuffer, [])
    defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, []) }
    guard let base = CVPixelBufferGetBaseAddress(pixelBuffer) else { return nil }

    let error: vImage_Error = rgba.withUnsafeBufferPointer { src in
      var srcBuffer = vImage_Buffer(
        data: UnsafeMutableRawPointer(mutating: src.baseAddress!),
        height: vImagePixelCount(height), width: vImagePixelCount(width),
        rowBytes: width * 4
      )
      var dstBuffer = vImage_Buffer(
        data: base,
        height: vImagePixelCount(height), width: vImagePixelCount(width),
        rowBytes: CVPixelBufferGetBytesPerRow(pixelBuffer)
      )
      // Bytes R,G,B,A → B,G,R,A; the mask selects the fourth byte (alpha),
      // which takes the background value 255.
      let permute: [UInt8] = [2, 1, 0, 3]
      let background: [UInt8] = [0, 0, 0, 255]
      return vImagePermuteChannelsWithMaskedInsert_ARGB8888(
        &srcBuffer, &dstBuffer, permute, 0x1, background, vImage_Flags(kvImageNoFlags)
      )
    }
    return error == kvImageNoError ? pixelBuffer : nil
  }

  /// Snapshot the rings and write them out. Runs on `saveQueue`.
  private func writeClip(to url: URL) throws {
    let (buffered, audio, formatDescription) = lock.withLock {
      (ring.video, ring.audio, ring.formatDescription)
    }
    guard let last = buffered.last, let formatDescription else { throw SaveError.empty }
    var video = buffered

    let lastDuration = CMSampleBufferGetDuration(last.buffer)
    let lastLength = lastDuration.isValid
      ? Int64(lastDuration.convertScale(Self.sampleRate, method: .default).value)
      : Int64(Self.nominalFrameSamples)
    let end = last.pts + max(1, lastLength)

    // The ring is trimmed only as frames arrive, so after the length was
    // shortened (say while paused) it may still hold the old length. Start
    // at the latest keyframe that still covers the current one.
    if let start = video.lastIndex(where: { $0.isKeyframe && $0.pts <= end - bufferLimit }),
       start > 0 {
      video.removeFirst(start)
    }
    let base = video[0].pts

    // Video, retimed to start at zero. Each sample lasts until the next.
    var videoBuffers: [CMSampleBuffer] = []
    videoBuffers.reserveCapacity(video.count)
    for (index, sample) in video.enumerated() {
      let next = index + 1 < video.count ? video[index + 1].pts : end
      let pts = CMTime(value: sample.pts - base, timescale: Self.sampleRate)
      var timing = CMSampleTimingInfo(
        duration: CMTime(value: next - sample.pts, timescale: Self.sampleRate),
        presentationTimeStamp: pts,
        decodeTimeStamp: pts
      )
      var copy: CMSampleBuffer?
      CMSampleBufferCreateCopyWithNewTiming(
        allocator: kCFAllocatorDefault, sampleBuffer: sample.buffer,
        sampleTimingEntryCount: 1, sampleTimingArray: &timing,
        sampleBufferOut: &copy
      )
      if let copy { videoBuffers.append(copy) }
    }

    // Audio from the first frame to the end of the last one, each chunk
    // placed at its own position. Anything the ring no longer holds (audio
    // trimmed while the encoder lagged) stays silent rather than pulling the
    // rest of the track early.
    var pcm = [Float](repeating: 0, count: Int(end - base) * 2)
    for chunk in audio where chunk.end > base && chunk.start < end {
      let from = max(base, chunk.start)
      let to = min(chunk.end, end)
      let src = Int(from - chunk.start) * 2
      let dst = Int(from - base) * 2
      let count = Int(to - from) * 2
      pcm.replaceSubrange(dst..<(dst + count), with: chunk.samples[src..<(src + count)])
    }
    let audioBuffers = Self.makeAudioBuffers(pcm)

    let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
    let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: nil,
                                        sourceFormatHint: formatDescription)
    let audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: [
      AVFormatIDKey: kAudioFormatMPEG4AAC,
      AVSampleRateKey: Double(Self.sampleRate),
      AVNumberOfChannelsKey: 2,
      AVEncoderBitRateKey: 192_000,
    ])
    videoInput.expectsMediaDataInRealTime = false
    audioInput.expectsMediaDataInRealTime = false
    guard writer.canAdd(videoInput), writer.canAdd(audioInput) else {
      throw SaveError.writerFailed(nil)
    }
    writer.add(videoInput)
    writer.add(audioInput)
    guard writer.startWriting() else { throw SaveError.writerFailed(writer.error) }
    writer.startSession(atSourceTime: .zero)

    // Feed whichever track is behind, so the writer can interleave, and
    // finish each input as soon as it runs dry: until then the writer holds
    // the other track back waiting for more. Both inputs are offline, so
    // waiting on readiness here only costs this queue.
    var videoIndex = 0
    var audioIndex = 0
    var videoOpen = true
    var audioOpen = true
    // Neither input taking data for this long means the writer is stuck;
    // give up so later saves are not queued behind this one forever.
    var idleWaits = 0
    let maxIdleWaits = 5_000
    while videoOpen || audioOpen {
      guard writer.status == .writing else { throw SaveError.writerFailed(writer.error) }
      if videoOpen && videoIndex == videoBuffers.count {
        videoInput.markAsFinished()
        videoOpen = false
      }
      if audioOpen && audioIndex == audioBuffers.count {
        audioInput.markAsFinished()
        audioOpen = false
      }
      let videoTime = videoOpen
        ? videoBuffers[videoIndex].presentationTimeStamp : .positiveInfinity
      let audioTime = audioOpen
        ? audioBuffers[audioIndex].presentationTimeStamp : .positiveInfinity
      if videoOpen, videoTime <= audioTime || !audioInput.isReadyForMoreMediaData,
         videoInput.isReadyForMoreMediaData {
        if !videoInput.append(videoBuffers[videoIndex]) {
          throw SaveError.writerFailed(writer.error)
        }
        videoIndex += 1
        idleWaits = 0
      } else if audioOpen, audioInput.isReadyForMoreMediaData {
        if !audioInput.append(audioBuffers[audioIndex]) {
          throw SaveError.writerFailed(writer.error)
        }
        audioIndex += 1
        idleWaits = 0
      } else if videoOpen || audioOpen {
        idleWaits += 1
        if idleWaits > maxIdleWaits {
          writer.cancelWriting()
          throw SaveError.writerFailed(nil)
        }
        usleep(1_000)
      }
    }
    writer.endSession(atSourceTime: CMTime(value: end - base, timescale: Self.sampleRate))

    let done = DispatchSemaphore(value: 0)
    let box = WriterBox(writer: writer)
    box.writer.finishWriting { done.signal() }
    if done.wait(timeout: .now() + 10) == .timedOut {
      writer.cancelWriting()
      throw SaveError.writerFailed(nil)
    }
    guard writer.status == .completed else { throw SaveError.writerFailed(writer.error) }
  }

  private struct WriterBox: @unchecked Sendable { let writer: AVAssetWriter }

  /// Split interleaved stereo PCM into sample buffers of 4096 frames, timed
  /// from zero.
  private static func makeAudioBuffers(_ pcm: [Float]) -> [CMSampleBuffer] {
    var asbd = AudioStreamBasicDescription(
      mSampleRate: Double(sampleRate),
      mFormatID: kAudioFormatLinearPCM,
      mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
      mBytesPerPacket: 8, mFramesPerPacket: 1, mBytesPerFrame: 8,
      mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0
    )
    var format: CMAudioFormatDescription?
    guard CMAudioFormatDescriptionCreate(
      allocator: kCFAllocatorDefault, asbd: &asbd,
      layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil,
      extensions: nil, formatDescriptionOut: &format
    ) == noErr, let format else { return [] }

    let framesPerBuffer = 4096
    let totalFrames = pcm.count / 2
    var buffers: [CMSampleBuffer] = []
    var frame = 0
    while frame < totalFrames {
      let count = min(framesPerBuffer, totalFrames - frame)
      let byteCount = count * 8
      var block: CMBlockBuffer?
      guard CMBlockBufferCreateWithMemoryBlock(
        allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: byteCount,
        blockAllocator: nil, customBlockSource: nil,
        offsetToData: 0, dataLength: byteCount, flags: 0, blockBufferOut: &block
      ) == kCMBlockBufferNoErr, let block else { break }
      let copied = pcm.withUnsafeBufferPointer { ptr in
        CMBlockBufferReplaceDataBytes(
          with: ptr.baseAddress!.advanced(by: frame * 2), blockBuffer: block,
          offsetIntoDestination: 0, dataLength: byteCount
        )
      }
      guard copied == kCMBlockBufferNoErr else { break }

      var timing = CMSampleTimingInfo(
        duration: CMTime(value: 1, timescale: sampleRate),
        presentationTimeStamp: CMTime(value: Int64(frame), timescale: sampleRate),
        decodeTimeStamp: .invalid
      )
      var sampleSize = 8
      var sampleBuffer: CMSampleBuffer?
      guard CMSampleBufferCreate(
        allocator: kCFAllocatorDefault, dataBuffer: block, dataReady: true,
        makeDataReadyCallback: nil, refcon: nil, formatDescription: format,
        sampleCount: count, sampleTimingEntryCount: 1, sampleTimingArray: &timing,
        sampleSizeEntryCount: 1, sampleSizeArray: &sampleSize,
        sampleBufferOut: &sampleBuffer
      ) == noErr, let sampleBuffer else { break }
      buffers.append(sampleBuffer)
      frame += count
    }
    return buffers
  }
}
