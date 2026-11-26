import DistortionWavesKit
import SwiftUI

/// Timing and shape of the wave a save-state load plays.
enum LoadWaveStyle {
  /// The centre ring, shortened to about the reset dissolve's length: the
  /// machine waits for it.
  static let style: DistortionWaveStyle = {
    var style = DistortionWaveStyle(type: .center)
    // The screen has square corners. Zero divides by zero in the rim shader.
    style.cornerRadius = 1
    style.travel = 1.6
    style.rimFade = 1.3
    style.hairlineLinger = 0.4
    style.hairlineFade = 1.0
    style.particleLife = 1.5
    return style
  }()

  /// Seconds from the start of the wave until its edges have cleared.
  static var duration: TimeInterval { style.duration }
}

/// Carries the screen from the frame before a save-state load to the frame
/// after it, as a ring opening from the centre.
struct LoadWaveView: View {
  let wave: EmulatorViewModel.LoadWave
  let size: CGSize
  let onFinish: () -> Void

  @State private var revealed = false

  var body: some View {
    let side = 24.0
    let source = CGRect(x: (size.width - side) / 2, y: (size.height - side) / 2,
                        width: side, height: side)
    DistortionWave(isRevealed: revealed, source: source, style: LoadWaveStyle.style,
                   onFinish: onFinish) {
      screen(wave.before)
    } revealed: {
      screen(wave.after)
    }
    .frame(width: size.width, height: size.height)
    // The wave runs on a change of `isRevealed`, so it has to start false.
    .task { revealed = true }
  }

  private func screen(_ frame: EmulatorViewModel.LoadWaveFrame) -> some View {
    // Raw frames are 640×400 and keep their pixels; filtered ones are already
    // at display size.
    Image(nsImage: frame.image)
      .resizable()
      .interpolation(frame.isFiltered ? .high : .none)
      .background(Color.black)
  }
}
