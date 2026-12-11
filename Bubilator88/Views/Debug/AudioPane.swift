import SwiftUI
@_spi(Debug) import Bubilator88Core

/// Audio debug pane — two-column HSplitView: Activity/Mute | Spectrum.
///
/// Each channel bar shows live activity and acts as a mute toggle:
/// - Unmuted + active  → green fill
/// - Unmuted + silent  → dim gray background
/// - Muted (any)       → red background, red label, no fill
struct AudioPane: View {
  @Bindable var session: DebugSession
  let viewModel: EmulatorViewModel

  // MARK: - Poll state

  @State private var fmKeyOn:     UInt8 = 0
  @State private var ssgVolume:   (UInt8, UInt8, UInt8) = (0, 0, 0)
  @State private var ssgMixer:    UInt8 = 0xFF
  @State private var rhythmKey:   UInt8 = 0
  @State private var adpcmActive: Bool  = false
  @State private var underrun:    AudioOutput.UnderrunStats = .init(events: 0, samples: 0, secondsSinceLast: nil,
                                                                    droppedSamples: 0, targetMs: 0, ioFrames: 0)

  // MARK: - Mute state (ephemeral — resets to all-on when the debug window closes)

  @State private var muteMask: PC88.DebugChannelMask = .all

  // MARK: - Meter geometry
  //
  // A meter bar has no text to size itself from, so its geometry is tied to
  // the label underneath it with @ScaledMetric: the bars grow with the user's
  // text size instead of staying at a fixed pixel size.

  @ScaledMetric(relativeTo: .caption2) private var barWidth:     CGFloat = 22
  @ScaledMetric(relativeTo: .caption2) private var barHeight:    CGFloat = 36
  @ScaledMetric(relativeTo: .caption2) private var barMinFill:   CGFloat = 3

  // MARK: - Spectrum state

  @State private var analyzer = SpectrumAnalyzer()
  @State private var spectrumBands: [Float] = Array(repeating: -60, count: 32)
  @State private var spectrumTask: Task<Void, Never>?
  @State private var pollTask:     Task<Void, Never>?

  // MARK: - Body

  var body: some View {
    HSplitView {
      // ── Left: Activity + Mute ────────────────────────────────────
      ScrollView {
        VStack(alignment: .leading, spacing: 8) {
          HStack {
            Text("Activity").font(.headline)
            Spacer()
            Button("All On") {
              muteMask = .all
              viewModel.applyDebugChannelMask(muteMask)
            }
            .controlSize(.mini)
            .help("Unmute every channel")
            Button("All Off") {
              muteMask = PC88.DebugChannelMask(fm: 0, ssg: 0, rhythm: 0, adpcm: false)
              viewModel.applyDebugChannelMask(muteMask)
            }
            .controlSize(.mini)
            .help("Mute every channel")
          }

          // Row 1: FM | SSG
          HStack(alignment: .top, spacing: 6) {
            GroupBox("FM") {
              HStack(spacing: 4) {
                ForEach(0..<6, id: \.self) { ch in
                  let isOn  = (fmKeyOn >> ch) & 1 != 0
                  let muted = (muteMask.fm >> ch) & 1 == 0
                  channelBar(label: "\(ch+1)", isOn: isOn,
                             fraction: isOn ? 1.0 : 0.0, muted: muted) {
                    if muted { muteMask.fm |= UInt8(1 << ch) } else { muteMask.fm &= ~UInt8(1 << ch) }
                    viewModel.applyDebugChannelMask(muteMask)
                  }
                  .help(muted ? "FM \(ch+1): muted" : "FM \(ch+1): not muted")
                }
              }
              .padding(.vertical, 2)
            }

            GroupBox("SSG") {
              HStack(spacing: 4) {
                ForEach(0..<3, id: \.self) { ch in
                  let vol     = ch == 0 ? ssgVolume.0 : ch == 1 ? ssgVolume.1 : ssgVolume.2
                  let toneOn  = (ssgMixer >> ch) & 1 == 0
                  let noiseOn = (ssgMixer >> (ch + 3)) & 1 == 0
                  let active  = (toneOn || noiseOn) && (vol & 0x1F) > 0
                  let muted   = (muteMask.ssg >> ch) & 1 == 0
                  let lbl     = ["A","B","C"][ch]
                  channelBar(label: lbl, isOn: active,
                             fraction: active ? Double(vol & 0x0F) / 15.0 : 0,
                             muted: muted) {
                    if muted { muteMask.ssg |= UInt8(1 << ch) } else { muteMask.ssg &= ~UInt8(1 << ch) }
                    viewModel.applyDebugChannelMask(muteMask)
                  }
                  .help(muted ? "SSG \(lbl): muted" : "SSG \(lbl): not muted")
                }
              }
              .padding(.vertical, 2)
            }
          }

          // Row 2: Rhythm | ADPCM
          HStack(alignment: .top, spacing: 6) {
            GroupBox("Rhythm") {
              HStack(spacing: 4) {
                let names = ["BD","SD","TOP","HH","TOM","RIM"]
                ForEach(0..<6, id: \.self) { i in
                  let isOn  = (rhythmKey >> i) & 1 != 0
                  let muted = (muteMask.rhythm >> i) & 1 == 0
                  channelBar(label: names[i], isOn: isOn,
                             fraction: isOn ? 1.0 : 0.0, muted: muted) {
                    if muted { muteMask.rhythm |= UInt8(1 << i) } else { muteMask.rhythm &= ~UInt8(1 << i) }
                    viewModel.applyDebugChannelMask(muteMask)
                  }
                  .help(muted ? "\(names[i]): muted" : "\(names[i]): not muted")
                }
              }
              .padding(.vertical, 2)
            }

            GroupBox("ADPCM") {
              let muted = !muteMask.adpcm
              channelBar(label: "ADC", isOn: adpcmActive,
                         fraction: adpcmActive ? 1.0 : 0.0, muted: muted) {
                muteMask.adpcm.toggle()
                viewModel.applyDebugChannelMask(muteMask)
              }
              .help(muted ? "ADPCM: muted" : "ADPCM: not muted")
              .padding(.vertical, 2)
            }
          }

          // Row 3: Underrun diagnostics (buffer dry-out → audible dropout).
          // Kept below the channel rows: it reports on the output stage, not
          // on a chip voice, so it does not belong between them.
          GroupBox("Underrun") {
            HStack(spacing: 12) {
              VStack(alignment: .leading, spacing: 2) {
                Text("Events: \(underrun.events)")
                Text("Samples: \(underrun.samples)")
                if let since = underrun.secondsSinceLast {
                  Text(String(format: "Last: %.1fs ago", since))
                } else {
                  Text("Last: —")
                }
              }
              .font(.system(.caption, design: .monospaced))
              .foregroundStyle(underrun.events > 0 ? Color.orange : Color.secondary)
              VStack(alignment: .leading, spacing: 2) {
                Text(String(format: "Target: %.1fms", underrun.targetMs))
                Text("IO: \(underrun.ioFrames) frames")
                Text("Dropped: \(underrun.droppedSamples)")
              }
              .font(.system(.caption, design: .monospaced))
              .foregroundStyle(Color.secondary)
              Spacer()
              Button("Reset") {
                viewModel.audio.resetUnderrunStats()
                underrun = viewModel.audio.underrunSnapshot()
              }
              .controlSize(.mini)
            }
            .padding(.vertical, 2)
          }
        }
        .padding(12)
      }
      .frame(minWidth: 180, idealWidth: 240)

      // ── Right: Spectrum ───────────────────────────────────────────
      VStack(alignment: .leading, spacing: 8) {
        Text("Spectrum")
          .font(.headline)
          .padding([.top, .horizontal], 12)

        Canvas { ctx, size in
          let bands    = spectrumBands
          guard !bands.isEmpty else { return }
          let bw       = size.width / CGFloat(bands.count)
          let minDB: Float = -60
          let dbRange: Float = 60

          for (i, db) in bands.enumerated() {
            let frac  = CGFloat(max(0, (db - minDB) / dbRange))
            let barH  = size.height * frac
            let rect  = CGRect(x: CGFloat(i) * bw + 1,
                               y: size.height - barH,
                               width: max(1, bw - 2), height: barH)
            let hue   = 0.33 - 0.33 * frac
            ctx.fill(Path(rect), with: .color(
              Color(hue: hue, saturation: 0.9, brightness: 0.85)))
          }
          for guidedB: Float in [-30, -60] {
            let frac = CGFloat((guidedB - minDB) / dbRange)
            let y    = size.height * (1 - frac)
            let path = Path { p in
              p.move(to: CGPoint(x: 0, y: y))
              p.addLine(to: CGPoint(x: size.width, y: y))
            }
            ctx.stroke(path, with: .color(.secondary.opacity(0.3)), lineWidth: 0.5)
          }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.08))
        .clipShape(.rect(cornerRadius: 4))
        .padding(.horizontal, 12)

        HStack {
          Text("20 Hz").font(.caption2).foregroundStyle(.secondary)
          Spacer()
          Text("22 kHz").font(.caption2).foregroundStyle(.secondary)
        }
        .padding([.bottom, .horizontal], 12)
      }
      .frame(minWidth: 160, idealWidth: 260)
    }
    .onAppear {
      viewModel.applyDebugChannelMask(muteMask)
      pollOnce()
      startPolling()
      installSpectrumTap()
      startSpectrumTask()
    }
    .onDisappear {
      pollTask?.cancel();     pollTask = nil
      spectrumTask?.cancel(); spectrumTask = nil
      viewModel.audio.removeSpectrumTap()
      analyzer.reset()
    }
  }

  // MARK: - Channel bar (activity + mute toggle)

  /// Compact vertical bar that shows activity and acts as a mute toggle.
  ///
  /// - Unmuted + active  → green fill
  /// - Unmuted + silent  → dim gray background, no fill
  /// - Muted             → red background, red label, no fill
  @ViewBuilder
  private func channelBar(
    label:    String,
    isOn:     Bool,
    fraction: Double,
    muted:    Bool,
    toggle:   @escaping () -> Void
  ) -> some View {
    Button(action: toggle) {
      VStack(spacing: 2) {
        ZStack(alignment: .bottom) {
          RoundedRectangle(cornerRadius: 2)
            .fill(muted ? Color.red.opacity(0.25) : Color.secondary.opacity(0.15))
            .frame(width: barWidth, height: barHeight)
          if !muted && isOn {
            RoundedRectangle(cornerRadius: 2)
              .fill(Color.green)
              .frame(width: barWidth, height: max(barMinFill, barHeight * fraction))
          }
        }
        Text(label)
          .font(.system(.caption2, design: .monospaced))
          .lineLimit(1)
          .foregroundStyle(muted ? Color.red : (isOn ? Color.primary : Color.secondary))
      }
      .frame(maxWidth: .infinity)
    }
    .buttonStyle(.plain)
  }

  // MARK: - Spectrum helpers

  private func installSpectrumTap() {
    let a = analyzer
    viewModel.audio.installSpectrumTap { [weak a] buf in a?.process(buffer: buf) }
  }

  private func startSpectrumTask() {
    spectrumTask?.cancel()
    spectrumTask = Task {
      while !Task.isCancelled {
        try? await Task.sleep(for: .milliseconds(33))
        guard !Task.isCancelled else { break }
        spectrumBands = analyzer.currentBands
      }
    }
  }

  // MARK: - Polling

  private func startPolling() {
    pollTask?.cancel()
    pollTask = Task {
      while !Task.isCancelled {
        try? await Task.sleep(for: .milliseconds(100))
        guard !Task.isCancelled else { break }
        pollOnce()
      }
    }
  }

  private func pollOnce() {
    // Underrun counters live on AudioOutput itself (audio-thread atomics), not
    // the machine's soundState, so they're read directly rather than through
    // the emulation queue.
    underrun = viewModel.audio.underrunSnapshot()

    // Use DispatchQueue.main.async instead of Task { @MainActor } to avoid
    // per-poll Task allocation overhead at the 100 ms polling rate.
    viewModel.emu.async { s in
      let state = s.pc88.soundState
      let fm    = state.fmKeyOn
      let vols  = (state.ssgVolume[0],
                   state.ssgVolume[1],
                   state.ssgVolume[2])
      let mixer = state.ssgMixer
      let rhy   = state.rhythmKeyOn
      let adc   = state.adpcmPlaying
      DispatchQueue.main.async {
        fmKeyOn     = fm
        ssgVolume   = vols
        ssgMixer    = mixer
        rhythmKey   = rhy
        adpcmActive = adc
      }
    }
  }
}
