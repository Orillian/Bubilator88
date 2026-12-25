import Bubilator88Core
import Foundation
import Testing
@testable import Bubilator88

@MainActor
struct GameFileTests {

  private func info(_ vm: EmulatorViewModel, _ fileName: String) -> EmulatorViewModel.DriveState {
    let info = vm.makeDirectDiskInfo(allImages: [D88Disk()], fileName: fileName, imageIndex: 0,
                                     sourceURL: URL(filePath: "/d/\(fileName)"))
    return .init(name: fileName, fileName: fileName, info: info, writeProtected: false)
  }

  // MARK: - Names

  @Test("Names match ignoring case and Unicode normalization, the copy's name included")
  func matching() {
    let game = GameFile(name: "ガゼル.ZIP", copyName: "DiskA.d88")
    #expect(game.matches("ガゼル.zip".decomposedStringWithCanonicalMapping))
    #expect(game.matches("diska.D88"))
    #expect(!game.matches("DiskB.d88"))
    #expect(game.names == ["ガゼル.ZIP", "DiskA.d88"])
  }

  @Test("A disk from an archive goes by the archive, whatever image is in")
  func archiveName() {
    let info = MountedDiskInfo(
      sourceURL: URL(filePath: "/cache/abc/game.d88"), archiveEntryName: "game.d88",
      originArchiveURL: URL(filePath: "/games/Game.zip"),
      imageNames: ["DISK A", "DISK B"], currentImageIndex: 1, fileName: "Game", imageGroups: [])
    #expect(info.gameFile() == GameFile(name: "Game.zip"))
  }

  @Test("A disk known only by its cached copy goes by its archive, and keeps the copy's name")
  func cachedCopy() throws {
    let root = FileManager.default.temporaryDirectory
      .appending(component: "GameFileTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: root) }
    let cache = DiskCacheManager(root: root)
    let dir = try cache.ensureCached(archiveURL: URL(filePath: "/games/Game.zip"),
                                     archiveData: Data(repeating: 1, count: 50),
                                     entries: [ArchiveEntry(filename: "DiskA.d88", data: Data([1]))])
    let cached = try #require(cache.cachedEntryURL(in: dir, entryName: "DiskA.d88"))
    let info = EmulatorViewModel().makeDirectDiskInfo(
      allImages: [D88Disk()], fileName: "Game", imageIndex: 0, sourceURL: cached)
    #expect(info.gameFile(cache: cache) == GameFile(name: "Game.zip", copyName: "DiskA.d88"))
  }

  @Test("A file that has moved since the state was saved keeps its name")
  func missingFile() {
    var info = MountedDiskInfo(sourceURL: nil, archiveEntryName: nil, originArchiveURL: nil,
                               imageNames: ["YS"], currentImageIndex: 0, fileName: "Ys", imageGroups: [])
    #expect(info.gameFile() == GameFile(name: "Ys"))
    info.missingSourceURL = URL(filePath: "/old/Ys.d88")
    #expect(info.gameFile() == GameFile(name: "Ys.d88"))
  }

  // MARK: - The running game

  @Test("The first disk into drive 1 is the game; drive 2 never is")
  func firstDisk() {
    let vm = EmulatorViewModel()
    #expect(vm.game == nil)
    vm.applyDriveState(info(vm, "User.d88"), drive: 1)
    #expect(vm.game == nil)
    vm.applyDriveState(info(vm, "A.d88"), drive: 0)
    #expect(vm.game?.name == "A.d88")
    #expect(vm.gameController.gameDiskFile == "A.d88")
  }

  @Test("Swapping disks keeps the game until the next boot")
  func swapKeepsGame() {
    let vm = EmulatorViewModel()
    vm.applyDriveState(info(vm, "A.d88"), drive: 0)
    vm.applyDriveState(.empty, drive: 0)
    vm.applyDriveState(info(vm, "C.d88"), drive: 0)
    #expect(vm.game?.name == "A.d88")
    vm.identifyGame()
    #expect(vm.game?.name == "C.d88")
    #expect(vm.gameController.gameDiskFile == "C.d88")
    vm.applyDriveState(.empty, drive: 0)
    vm.identifyGame()
    #expect(vm.game == nil)
  }

  @Test("A CD boots before the disk, and stays the game when it comes out")
  func cdIsTheGame() {
    let vm = EmulatorViewModel()
    vm.applyDriveState(info(vm, "A.d88"), drive: 0)
    vm.isCDMounted = true
    vm.cdSourceURL = URL(filePath: "/cd/Game.cue")
    vm.emu.sync { s in
      s.pc88.loadCDBios([UInt8](repeating: 0, count: 0x10000))
      s.pc88.cdDriveInstalled = true
      s.pc88.reset()
    }
    vm.identifyGame()
    #expect(vm.game?.name == "Game.cue")
    vm.clearCDDisplay()
    vm.applyDriveState(info(vm, "User.d88"), drive: 0)
    #expect(vm.game?.name == "Game.cue")
  }

  @Test("A CD put in without booting it is not the game")
  func unbootedCD() {
    let vm = EmulatorViewModel()
    vm.isCDMounted = true
    vm.cdSourceURL = URL(filePath: "/cd/Game.cue")
    vm.applyDriveState(info(vm, "A.d88"), drive: 0)
    #expect(vm.game?.name == "A.d88")
  }
}

@MainActor
struct JSONFileTests {

  @Test("A file that cannot be read is kept aside, not written over")
  func unreadableFileIsKept() throws {
    let folder = FileManager.default.temporaryDirectory
      .appending(component: "JSONFileTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = JSONFile<[String]>(url: folder.appending(component: "Data.json"))
    #expect(file.load() == nil)
    file.save(["a"])
    #expect(file.load() == ["a"])

    let broken = Data(#"["a", "#.utf8)
    try broken.write(to: file.url)
    #expect(file.load() == nil)
    file.save(["b"])
    let names = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
    #expect(names.count == 2)
    let aside = try #require(names.first { $0.hasPrefix("Data.unreadable-") && $0.hasSuffix(".json") })
    #expect(try Data(contentsOf: folder.appending(component: aside)) == broken)
    #expect(file.load() == ["b"])
  }
}
