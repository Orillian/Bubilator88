import Testing
import Foundation
@testable import Bubilator88
import Bubilator88Core

/// Mounting two files at once with Drive 1&2, and the Recent Files entry the
/// pair leaves behind.
@MainActor
struct MountDiskPairTests {

  /// Writes a D88 of header-only images named `images` and returns its URL.
  private func writeD88(_ fileName: String, images: [String], in folder: URL) throws -> URL {
    var bytes: [UInt8] = []
    for name in images {
      var disk = D88Disk()
      disk.name = name
      bytes += try #require(disk.serialize())
    }
    let url = folder.appending(component: fileName)
    try Data(bytes).write(to: url)
    return url
  }

  /// Runs `body` in a folder of its own, then removes the folder.
  private func withFolder(_ body: (URL) throws -> Void) throws {
    let folder = URL(filePath: NSTemporaryDirectory(), directoryHint: .isDirectory)
      .appending(component: "MountDiskPairTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    try body(folder)
  }

  @Test("Two files go into the drives in name order, whatever order they come in")
  func mountsInNameOrder() throws {
    try withFolder { folder in
      let one = try writeD88("Game 2.d88", images: ["DiskA"], in: folder)
      let two = try writeD88("Game 10.d88", images: ["DiskB"], in: folder)
      let vm = EmulatorViewModel()

      #expect(vm.mountDisks(urls: [two, one]))
      #expect(vm.drive0Name == "DiskA")
      #expect(vm.drive1Name == "DiskB")
      #expect(vm.drive0Info?.sourceURL == one)
      #expect(vm.drive1Info?.sourceURL == two)
    }
  }

  @Test("A name that starts another one comes first")
  func shorterNameFirst() {
    let urls = ["/d/Game2.d88", "/d/Game.d88"].map { URL(filePath: $0) }
    #expect(EmulatorViewModel.inDriveOrder(urls).map(\.lastPathComponent) == ["Game.d88", "Game2.d88"])
  }

  @Test("Files of the same name go by their folders")
  func sameNameByFolder() {
    let urls = ["/d/Disk 2/GAME.d88", "/d/Disk 1/GAME.d88"].map { URL(filePath: $0) }
    #expect(EmulatorViewModel.inDriveOrder(urls) == urls.reversed())
  }

  /// The write a game just made is still waiting for the debounce when its disk
  /// is opened again; mounting the bytes from before it would lose the save.
  @Test("Opening a mounted disk again reads what was just written to it", arguments: [1, 2])
  func pendingWriteIsReadBack(fileCount: Int) throws {
    try withFolder { folder in
      let urls = try ["A", "B"].prefix(fileCount).map {
        try writeD88("\($0).d88", images: ["Old"], in: folder)
      }
      let vm = EmulatorViewModel()
      vm.mountDisks(urls: urls)
      let drive = fileCount - 1
      vm.diskWriteBackScheduler.writeBack = { _ in
        _ = try? writeD88(urls[drive].lastPathComponent, images: ["New"], in: folder)
      }
      vm.diskWriteBackScheduler.schedule(drive: drive)

      vm.mountDisks(urls: urls)
      #expect((drive == 0 ? vm.drive0Name : vm.drive1Name) == "New")
    }
  }

  @Test("Each file of a pair mounts its first image and keeps its own image list")
  func multiImageFiles() throws {
    try withFolder { folder in
      let one = try writeD88("A.d88", images: ["A1", "A2"], in: folder)
      let two = try writeD88("B.d88", images: ["B1", "B2"], in: folder)
      let vm = EmulatorViewModel()

      #expect(vm.mountDisks(urls: [one, two]))
      #expect(vm.drive1Name == "B1")
      #expect(vm.drive1Info?.currentImageIndex == 0)
      #expect(vm.drive1Info?.imageNames == ["B1", "B2"])
    }
  }

  @Test("A bad second file leaves both drives as they were")
  func badFileMountsNothing() throws {
    try withFolder { folder in
      let old = try writeD88("Old.d88", images: ["Old"], in: folder)
      let good = try writeD88("A.d88", images: ["A"], in: folder)
      let bad = folder.appending(component: "B.d88")
      try Data([1, 2, 3]).write(to: bad)
      let vm = EmulatorViewModel()
      vm.mountDisk(url: old, drive: 0)

      #expect(!vm.mountDisks(urls: [good, bad]))
      #expect(vm.drive0Name == "Old")
      #expect(vm.drive1Name == nil)
    }
  }

  @Test("Three files mount nothing")
  func threeFiles() throws {
    try withFolder { folder in
      let urls = try ["A", "B", "C"].map { try writeD88("\($0).d88", images: [$0], in: folder) }
      let vm = EmulatorViewModel()
      #expect(!vm.mountDisks(urls: urls))
      #expect(vm.drive0Name == nil)
    }
  }

  @Test("A pair is one Recent Files entry that opens both disks")
  func pairIsOneRecentEntry() throws {
    try withFolder { folder in
      let one = try writeD88("A.d88", images: ["A"], in: folder)
      let two = try writeD88("B.d88", images: ["B"], in: folder)
      let vm = EmulatorViewModel()
      vm.mountDisks(urls: [one])
      vm.mountDisks(urls: [one, two])
      vm.mountDisks(urls: [two, one])

      let entries = Settings.shared.recentDiskFiles.filter {
        $0.filePath.contains(folder.lastPathComponent)
      }
      #expect(entries.map { $0.companion?.displayName } == ["B.d88", nil])
      let pair = try #require(entries.first)
      #expect(pair.menuTitle.hasPrefix("A.d88 + B.d88 — "))
      #expect(pair.resolveURLs()?.map(\.lastPathComponent) == ["A.d88", "B.d88"])

      try FileManager.default.removeItem(at: two)
      #expect(pair.resolveURLs() == nil)
    }
  }

  /// The tests run on the user's own settings.
  @Test("Tests leave the saved Recent Files list alone")
  func savedListIsUntouched() throws {
    try withFolder { folder in
      let disk = try writeD88("A.d88", images: ["A"], in: folder)
      let saved = UserDefaults.standard.data(forKey: "recentDiskFiles")
      EmulatorViewModel().mountDisk(url: disk, drive: 0)
      #expect(Settings.shared.recentDiskFiles.first?.displayName == "A.d88")
      #expect(UserDefaults.standard.data(forKey: "recentDiskFiles") == saved)
    }
  }

  @Test("Recent Files entries saved before pairs still load")
  func decodesOldEntry() throws {
    let json = #"{"filePath":"/d/a.d88","bookmark":"","displayName":"a.d88","displayDir":"~/d"}"#
    let entry = try JSONDecoder().decode(RecentDiskEntry.self, from: Data(json.utf8))
    #expect(entry.companion == nil)
    #expect(entry.id == "/d/a.d88")
    #expect(entry.menuTitle == "a.d88 — ~/d")
  }

  @Test("Mount and Reset waits for the image to be picked; plain Mount never resets")
  func mountAndReset() throws {
    try withFolder { folder in
      let single = try writeD88("A.d88", images: ["A"], in: folder)
      let multi = try writeD88("B.d88", images: ["B1", "B2"], in: folder)
      let vm = EmulatorViewModel()
      defer { vm.stop() }

      vm.diskPickerResets = false
      vm.openDisk(url: single, drive: 0)
      #expect(vm.drive0Name == "A")
      #expect(!vm.wantsToRun)

      vm.diskPickerResets = true
      vm.openDisk(url: multi, drive: 1)
      #expect(vm.pickerContext != nil)
      #expect(!vm.wantsToRun)

      vm.mountSelectedImage(index: 1)
      #expect(vm.drive1Name == "B2")
      #expect(vm.wantsToRun)
      #expect(!vm.diskPickerResets)
    }
  }

  @Test("Mount and Reset does not reset when the file is no disk")
  func mountAndResetBadFile() throws {
    try withFolder { folder in
      let bad = folder.appending(component: "B.d88")
      try Data([1, 2, 3]).write(to: bad)
      let vm = EmulatorViewModel()
      vm.diskPickerResets = true
      vm.openDisk(url: bad, drive: 0)
      #expect(!vm.wantsToRun)
    }
  }

  @Test("Auto Boot resets after a mount in both drives, and only when it is on")
  func autoBoot() throws {
    let saved = Settings.shared.diskAutoBoot
    let wasStored = UserDefaults.standard.object(forKey: "diskAutoBoot") != nil
    defer {
      Settings.shared.diskAutoBoot = saved
      if !wasStored { UserDefaults.standard.removeObject(forKey: "diskAutoBoot") }
    }
    try withFolder { folder in
      let disk = try writeD88("A.d88", images: ["A"], in: folder)
      let vm = EmulatorViewModel()
      defer { vm.stop() }

      Settings.shared.diskAutoBoot = false
      vm.openDisks(urls: [disk])
      #expect(vm.drive0Name == "A")
      #expect(!vm.wantsToRun)

      // With a CD in, the disk is for the CD title.
      Settings.shared.diskAutoBoot = true
      vm.isCDMounted = true
      vm.openDisks(urls: [disk])
      #expect(vm.isCDMounted)
      #expect(!vm.wantsToRun)
      vm.isCDMounted = false

      // A reset always leaves the machine running.
      vm.openDisks(urls: [disk])
      #expect(vm.wantsToRun)
    }
  }

  @Test("Drive 1&2 > Mount and Reset resets with Auto Boot off or a CD in, but not after a bad file")
  func mountBothAndReset() throws {
    let saved = Settings.shared.diskAutoBoot
    let wasStored = UserDefaults.standard.object(forKey: "diskAutoBoot") != nil
    defer {
      Settings.shared.diskAutoBoot = saved
      if !wasStored { UserDefaults.standard.removeObject(forKey: "diskAutoBoot") }
    }
    try withFolder { folder in
      let disk = try writeD88("A.d88", images: ["A"], in: folder)
      let bad = folder.appending(component: "B.d88")
      try Data([1, 2, 3]).write(to: bad)
      Settings.shared.diskAutoBoot = false

      let vm = EmulatorViewModel()
      defer { vm.stop() }
      vm.openDisks(urls: [bad], thenReset: true)
      #expect(!vm.wantsToRun)

      // A panel cancelled after Mount and Reset... leaves its request behind;
      // Recent Files must not pick it up.
      vm.diskPickerResets = true
      vm.openDisks(urls: [disk])
      #expect(!vm.wantsToRun)

      vm.openDisks(urls: [disk], thenReset: true)
      #expect(vm.drive0Name == "A")
      #expect(vm.wantsToRun)

      let withCD = EmulatorViewModel()
      defer { withCD.stop() }
      withCD.isCDMounted = true
      withCD.openDisks(urls: [disk], thenReset: true)
      #expect(withCD.wantsToRun)
    }
  }
}
