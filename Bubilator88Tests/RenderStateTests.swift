import Bubilator88Core
import Testing
@testable import Bubilator88

/// Pins the pacing the loop's render state had while its fields lived on the
/// view model, so moving them behind `EmulationQueue` changes nothing the user
/// sees.
///
/// The mutating calls stay outside `#expect`: the macro cannot take them.
struct RenderStateTests {
  @Test func startsWithABlankFrame() {
    let render = RenderState()
    #expect(render.pixels.count == PC88.frameBufferSize)
    #expect(render.pixels.allSatisfy { $0 == 0 })
    #expect(render.sliceIndex == 0)
  }

  /// Disk lamps, tape progress and the OCR sample go out every 15th frame,
  /// about 4Hz at 60fps.
  @Test func uiUpdateIsDueOnEveryFifteenthFrame() {
    var render = RenderState()
    let due = (1...45).filter { _ in render.countUITick() }
    #expect(due == [15, 30, 45])
  }

  /// The pacer's target is published only when the rate moves by more than
  /// 0.01 Hz, starting from 0 so the first real rate always goes out.
  @Test func frameRateIsPublishedOnlyOnChange() {
    var render = RenderState()
    let first = render.noteFrameRate(59.92)
    let same = render.noteFrameRate(59.92)
    let jitter = render.noteFrameRate(59.925)
    let crtcChange = render.noteFrameRate(55.4)
    #expect(first)
    #expect(!same)
    #expect(!jitter)
    #expect(crtcChange)
  }
}
