import Bubilator88Core
import Dispatch
import Foundation
import Testing
@testable import Bubilator88

struct EmulationQueueTests {
  /// `async` work and a later `sync` run in order on the one serial queue, so
  /// a setting written without waiting is in place for the next reader.
  @Test func asyncLandsBeforeALaterSync() {
    let emu = EmulationQueue(label: "test.emu", machine: PC88())
    let dir = URL(filePath: "/tmp/scripts", directoryHint: .isDirectory)
    emu.async { $0.script.dir = dir }
    #expect(emu.sync { $0.script.dir } == dir)
  }

  @Test func automationSeesTheSameMachine() {
    let emu = EmulationQueue(label: "test.emu", machine: PC88())
    let viaState = emu.sync { ObjectIdentifier($0.pc88) }
    let viaAutomation = emu.withMachineForAutomation { ObjectIdentifier($0) }
    #expect(viaState == viaAutomation)
  }

  @Test func cheatCodesLiveInTheState() {
    let emu = EmulationQueue(label: "test.emu", machine: PC88())
    emu.sync { $0.activeCheatCodes = [[]] }
    #expect(emu.sync { $0.activeCheatCodes.count } == 1)
  }

  @Test func syncHandsOutOneState() {
    let emu = EmulationQueue(label: "test.emu", machine: PC88())
    let first = emu.sync { ObjectIdentifier($0) }
    let second = emu.sync { ObjectIdentifier($0) }
    #expect(first == second)
  }

  @Test func changesPersistBetweenCalls() {
    let emu = EmulationQueue(label: "test.emu", machine: PC88())
    emu.sync { $0.rewind.push(RewindSnapshot(state: Data([1]), thumbnail: nil)) }
    #expect(emu.sync { $0.rewind.count } == 1)
  }

  @Test func loopSettingsLiveInTheState() {
    let emu = EmulationQueue(label: "test.emu", machine: PC88())
    emu.sync { $0.loopSettings.hapticEnabled = true }
    #expect(emu.sync { $0.loopSettings.hapticEnabled })
  }

  @Test func scriptSessionLivesInTheState() {
    let emu = EmulationQueue(label: "test.emu", machine: PC88())
    let dir = URL(filePath: "/tmp/scripts", directoryHint: .isDirectory)
    emu.sync { $0.script.dir = dir }
    #expect(emu.sync { $0.script.dir } == dir)
  }
}
