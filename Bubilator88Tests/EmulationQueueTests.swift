import Dispatch
import Foundation
import Testing
@testable import Bubilator88

struct EmulationQueueTests {
  /// The view model's `emuQueue` is `emu.queue`. Code not yet moved behind
  /// `sync` still takes it directly, so `sync` must run on that same queue or
  /// the two stop excluding each other.
  @Test func syncRunsOnTheWrappedQueue() {
    let emu = EmulationQueue(label: "test.emu")
    let key = DispatchSpecificKey<Int>()
    emu.queue.setSpecific(key: key, value: 1)
    #expect(DispatchQueue.getSpecific(key: key) == nil)
    #expect(emu.sync { _ in DispatchQueue.getSpecific(key: key) } == 1)
  }

  @Test func syncHandsOutOneState() {
    let emu = EmulationQueue(label: "test.emu")
    let first = emu.sync { ObjectIdentifier($0) }
    let second = emu.sync { ObjectIdentifier($0) }
    #expect(first == second)
  }

  @Test func changesPersistBetweenCalls() {
    let emu = EmulationQueue(label: "test.emu")
    emu.sync { $0.rewind.push(RewindSnapshot(state: Data([1]), thumbnail: nil)) }
    #expect(emu.sync { $0.rewind.count } == 1)
  }

  @Test func loopSettingsLiveInTheState() {
    let emu = EmulationQueue(label: "test.emu")
    emu.sync { $0.loopSettings.hapticEnabled = true }
    #expect(emu.sync { $0.loopSettings.hapticEnabled })
  }

  @Test func scriptSessionLivesInTheState() {
    let emu = EmulationQueue(label: "test.emu")
    let dir = URL(filePath: "/tmp/scripts", directoryHint: .isDirectory)
    emu.sync { $0.script.dir = dir }
    #expect(emu.sync { $0.script.dir } == dir)
  }
}
