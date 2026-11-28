import AppKit
import Testing
@testable import Bubilator88

@MainActor
struct MachineControlTests {
  private func dissolve(_ trigger: EmulatorViewModel.DissolveSession.Trigger) -> ScreenOverlay {
    .dissolve(EmulatorViewModel.DissolveSession(
      snapshot: NSImage(), start: .now, mode: .forward, duration: 1, trigger: trigger))
  }

  private func loadWave() -> ScreenOverlay {
    .loadWave(EmulatorViewModel.LoadWave(
      id: UUID(), before: EmulatorViewModel.LoadWaveFrame(image: NSImage(), isFiltered: false)))
  }

  private func running() -> MachineControl {
    var control = MachineControl()
    control.hasStarted = true
    control.wantsToRun = true
    return control
  }

  @Test func runsOnlyWhenWanted() {
    #expect(!MachineControl().loopShouldRun)
    #expect(running().loopShouldRun)
  }

  @Test func resetDissolvePlaysOverTheRunningMachine() {
    var control = running()
    control.overlay = dissolve(.reset)
    #expect(control.loopShouldRun)
  }

  @Test(arguments: [true, false])
  func freezingOverlaysHoldTheMachine(quit: Bool) {
    var control = running()
    control.overlay = quit ? dissolve(.quit) : loadWave()
    #expect(!control.loopShouldRun)
    control.overlay = nil
    #expect(control.loopShouldRun)
  }

  /// Even when the quit dissolve could not snapshot the screen.
  @Test func quitSheetHoldsTheMachineWithoutAnOverlay() {
    var control = running()
    control.isQuitSheetUp = true
    #expect(!control.loopShouldRun)
  }

  /// Pause and Resume behind the sheet change only what happens after it.
  @Test func intentChangesBehindTheSheetApplyAfterIt() {
    var control = running()
    control.isQuitSheetUp = true
    control.overlay = dissolve(.quit)
    control.wantsToRun = false
    control.wantsToRun = true
    #expect(!control.loopShouldRun)
    control.isQuitSheetUp = false
    control.overlay = nil
    #expect(control.loopShouldRun)
  }

  /// A late completion of a replaced overlay leaves its replacement alone.
  @Test func endingAnOverlayChecksItsID() {
    var control = running()
    let replaced = dissolve(.reset)
    let current = loadWave()
    control.overlay = replaced
    control.overlay = current
    control.endOverlay(replaced.id)
    #expect(control.overlay?.id == current.id)
    control.endOverlay(current.id)
    #expect(control.overlay == nil)
  }
}
