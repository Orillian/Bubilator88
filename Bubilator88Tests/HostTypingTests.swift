import Testing
import Bubilator88Core
@testable import Bubilator88

/// The paste queue and the two sequencers that type through it, which the
/// view model keeps under one lock (`EmulatorViewModel.typing`).
struct HostTypingTests {

  @Test func idleUntilSomethingStarts() {
    let typing = HostTyping()
    #expect(!typing.isBusy)
    #expect(typing.isPasteEmpty)
  }

  @Test(arguments: ["paste", "tape", "memory"])
  func eachPartMakesItBusy(_ part: String) {
    let typing = HostTyping()
    switch part {
    case "paste": typing.enqueue("A")
    case "tape": typing.startTapeAutoBoot()
    default: typing.startMemoryImageBoot(image: [0x00])
    }
    #expect(typing.isBusy)
  }

  @Test func cancelAllStopsEverything() {
    let typing = HostTyping()
    typing.enqueue("RUN\n")
    typing.startTapeAutoBoot()
    typing.startMemoryImageBoot(image: [0x00])
    _ = typing.cancelAll()
    #expect(!typing.isBusy)
    #expect(typing.isPasteEmpty)
    #expect(!typing.isTapeAutoBootActive)
    #expect(!typing.isMemoryImageBootActive)
  }

  /// ESC in the middle of a paste must not leave the key it was holding down.
  @Test func cancelAllReleasesTheHeldKey() throws {
    let typing = HostTyping()
    typing.enqueue("A")
    var pressed: PC88Key?
    for _ in 0..<10 where pressed == nil {
      pressed = typing.tickPaste().first(where: \.down)?.key
    }
    let key = try #require(pressed)
    let released = typing.cancelAll()
    #expect(released.contains { $0.key == key && !$0.down })
  }
}
