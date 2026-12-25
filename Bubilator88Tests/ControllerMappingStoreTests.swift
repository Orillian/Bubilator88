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

/// The game is the disk drive 1 booted from: `EmulatorViewModel.bootDiskFile`.
@MainActor
struct BootDiskFileTests {

  private func info(_ vm: EmulatorViewModel, _ fileName: String) -> EmulatorViewModel.DriveState {
    let info = vm.makeDirectDiskInfo(allImages: [D88Disk()], fileName: fileName, imageIndex: 0,
                                     sourceURL: URL(filePath: "/d/\(fileName)"))
    return .init(name: fileName, fileName: fileName, info: info, writeProtected: false)
  }

  @Test("The first disk into drive 1 is the game; drive 2 never is")
  func firstDisk() {
    let vm = EmulatorViewModel()
    #expect(vm.bootDiskFile == nil)
    vm.applyDriveState(info(vm, "User.d88"), drive: 1)
    #expect(vm.bootDiskFile == nil)
    vm.applyDriveState(info(vm, "A.d88"), drive: 0)
    #expect(vm.bootDiskFile == "A.d88")
    #expect(vm.gameController.gameDiskFile == "A.d88")
  }

  @Test("Swapping disks keeps the game until the next boot")
  func swapKeepsGame() {
    let vm = EmulatorViewModel()
    vm.applyDriveState(info(vm, "A.d88"), drive: 0)
    vm.applyDriveState(.empty, drive: 0)
    #expect(vm.bootDiskFile == "A.d88")
    vm.applyDriveState(info(vm, "C.d88"), drive: 0)
    #expect(vm.bootDiskFile == "A.d88")
    vm.noteBootDisk()
    #expect(vm.bootDiskFile == "C.d88")
    #expect(vm.gameController.gameDiskFile == "C.d88")
    vm.applyDriveState(.empty, drive: 0)
    vm.noteBootDisk()
    #expect(vm.bootDiskFile == nil)
  }

  @Test("With a CD in, the disk in drive 1 is not the game")
  func cdBootsFirst() {
    let vm = EmulatorViewModel()
    vm.isCDMounted = true
    vm.applyDriveState(info(vm, "A.d88"), drive: 0)
    vm.noteBootDisk()
    #expect(vm.bootDiskFile == nil)
    // Nor does drive 2 bring it in once the CD is out.
    vm.isCDMounted = false
    vm.applyDriveState(info(vm, "User.d88"), drive: 1)
    #expect(vm.bootDiskFile == nil)
  }

  @Test("A disk known only by its cached copy goes by its archive")
  func cachedCopyNamesArchive() throws {
    let root = FileManager.default.temporaryDirectory
      .appending(component: "BootDiskFileTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: root) }
    let cache = DiskCacheManager(root: root)
    let dir = try cache.ensureCached(archiveURL: URL(filePath: "/games/Game.zip"),
                                     archiveData: Data(repeating: 1, count: 50),
                                     entries: [ArchiveEntry(filename: "DiskA.d88", data: Data([1]))])
    let cached = try #require(cache.cachedEntryURL(in: dir, entryName: "DiskA.d88"))

    let vm = EmulatorViewModel()
    let info = vm.makeDirectDiskInfo(allImages: [D88Disk()], fileName: "Game", imageIndex: 0,
                                     sourceURL: cached)
    vm.applyDriveState(.init(name: "", fileName: "Game", info: info, writeProtected: false), drive: 0)
    vm.noteBootDisk(cache: cache)
    #expect(vm.bootDiskFile == "Game.zip")
    // Control zones and cheats keep the key they have saved entries under.
    #expect(ClickZoneDiskKey(info: info).fileName == cached.lastPathComponent)
  }
}
