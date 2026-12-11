import Testing
import Foundation
import Bubilator88Core
@testable import Bubilator88

/// The main-thread copy of the machine's font (`EmulatorViewModel.fontGlyphs`),
/// which the software keyboard reads instead of the machine.
@MainActor
struct FontGlyphsTests {

  @Test func startsAsTheBuiltInFont() {
    let vm = EmulatorViewModel()
    #expect(vm.fontGlyphs.count == 256 * 8)
    #expect(vm.fontGlyphs == vm.builtInFont)
  }

  @Test func glyphMatchesTheMachine() {
    let vm = EmulatorViewModel()
    for code: UInt8 in [0x00, 0x41, 0xA1, 0xFF] {
      let machine = vm.emuQueue.sync { vm.pc88.glyph(for: code) }
      #expect(Array(vm.fontGlyph(for: code)) == machine)
    }
  }

  @Test func glyphOfAnEmptyTableIsBlank() {
    let vm = EmulatorViewModel()
    vm.fontGlyphs = []
    #expect(Array(vm.fontGlyph(for: 0x41)) == [UInt8](repeating: 0, count: 8))
  }
}
