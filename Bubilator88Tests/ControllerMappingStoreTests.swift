import Bubilator88Core
import Foundation
import Testing
@testable import Bubilator88

@MainActor
struct ControllerMappingStoreTests {

  private let space = ButtonAction.pc88Key(MappedKey(PC88Key.space))
  private let stop = ButtonAction.pc88Key(MappedKey(PC88Key.stop))

  private func tempURL() -> URL {
    FileManager.default.temporaryDirectory
      .appendingPathComponent("ControllerMappingStoreTests-\(UUID().uuidString)")
      .appendingPathComponent("ControllerMappings.json")
  }

  /// Runs `body` with a store on a file of its own, then removes the file.
  private func withStore(_ body: (ControllerMappingStore, URL) throws -> Void) rethrows {
    let url = tempURL()
    defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
    try body(ControllerMappingStore(fileURL: url), url)
  }

  @Test("A game's buttons survive a reload, a cleared button included")
  func roundTrip() {
    withStore { store, url in
      store.setAction(space, for: .buttonA, diskFile: "Ys.d88")
      store.setAction(.none, for: .buttonB, diskFile: "Ys.d88")

      let reloaded = ControllerMappingStore(fileURL: url)
      #expect(reloaded.buttons(for: "Ys.d88") == ["buttonA": space, "buttonB": ButtonAction.none])
    }
  }

  @Test("Disk files match ignoring case and Unicode normalization")
  func fileNameMatching() {
    withStore { store, _ in
      store.setAction(space, for: .buttonA, diskFile: "ガゼル.D88")
      store.setAction(stop, for: .buttonB, diskFile: "ガゼル.d88".decomposedStringWithCanonicalMapping)
      #expect(store.games.count == 1)
      #expect(store.buttons(for: "ガゼル.d88").count == 2)
      #expect(store.buttons(for: "Other.d88").isEmpty)
      #expect(store.buttons(for: nil).isEmpty)
    }
  }

  @Test("A game with no buttons left is dropped")
  func emptyGameIsDropped() {
    withStore { store, url in
      store.setAction(space, for: .buttonA, diskFile: "A.d88")
      store.setAction(space, for: .buttonB, diskFile: "A.d88")
      store.setAction(space, for: .buttonA, diskFile: "B.d88")
      store.removeAction(for: .buttonA, diskFile: "a.D88")
      #expect(store.buttons(for: "A.d88") == ["buttonB": space])
      store.removeAction(for: .buttonB, diskFile: "A.d88")
      #expect(store.games.map(\.diskFile) == ["B.d88"])
      store.removeGame(diskFile: "B.d88")
      #expect(ControllerMappingStore(fileURL: url).games.isEmpty)
    }
  }

  @Test("A game's buttons cover the shared mapping; the rest follow it")
  func overlay() {
    let shared = ControllerButtonMapping(buttons: ["buttonA": stop, "buttonB": stop])
    let mapping = shared.overlaid(with: ["buttonA": space, "buttonY": ButtonAction.none])
    #expect(mapping.action(for: .buttonA) == space)
    #expect(mapping.action(for: .buttonB) == stop)
    // Cleared for the game, so the default does not show through.
    #expect(mapping.action(for: .buttonY) == ButtonAction.none)
    #expect(mapping.action(for: .buttonX) == ControllerButtonMapping().action(for: .buttonX))
  }

  @Test("The manager resolves the running game's mapping, whatever the controller")
  func managerFollowsGame() {
    withStore { store, _ in
      store.setAction(space, for: .buttonStart, diskFile: "A.d88")
      let manager = GameControllerManager(gameMappings: store)
      let kinds = ["No Such Pad", "Another Pad"]
      #expect(kinds.allSatisfy { manager.effectiveMapping(for: $0).action(for: .buttonStart) == .none })
      manager.gameDiskFile = "A.d88"
      #expect(kinds.allSatisfy { manager.effectiveMapping(for: $0).action(for: .buttonStart) == space })
      // The shared mapping stays what it was.
      #expect(kinds.allSatisfy { manager.mapping(for: $0).action(for: .buttonStart) == .none })
      manager.gameDiskFile = "B.d88"
      #expect(kinds.allSatisfy { manager.effectiveMapping(for: $0).action(for: .buttonStart) == .none })
    }
  }
}
