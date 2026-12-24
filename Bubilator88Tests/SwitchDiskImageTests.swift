import Testing
import Foundation
@testable import Bubilator88
import Bubilator88Core

/// Related to docs/develop/DISK_WRITEBACK.md §2 — ensures that on a multi-entry
/// .d88, write-back after `switchDiskImage` lands in the correct bank.
///
/// The scenario of concern: mount a multi-entry D88 with Mount 0&1, switch to a
/// different entry with switchDiskImage, then have the game save. If the
/// write-back imageIndex is still the old one, it destroys the wrong bank.
///
/// The current defences:
/// 1. `switchDiskImage` updates `MountedDiskInfo.currentImageIndex`
/// 2. Before switching, `diskWriteBackScheduler.flushNow` commits a write-back
///    at the old index
/// 3. Write-back reads `drive0Info.currentImageIndex` at the moment it fires
///
/// Only all three together prevent the wrong bank being destroyed. These
/// ViewModel integration tests lock the behaviour in so a regression in the
/// ordering is caught.
@MainActor
struct SwitchDiskImageTests {

  /// Writes a three-bank multi-entry .d88 to a temporary file and returns its
  /// URL. Each bank is the minimum 688 bytes: header only, no tracks.
  private func writeMultiBankD88(banks: Int = 3) throws -> URL {
    var concatenated: [UInt8] = []
    for i in 0..<banks {
      var disk = D88Disk()
      disk.name = "Bank\(Character(UnicodeScalar(UInt8(0x41 + i))))"
      guard let bytes = disk.serialize() else {
        throw NSError(domain: "Test", code: 0)
      }
      concatenated.append(contentsOf: bytes)
    }
    let url = URL(filePath: NSTemporaryDirectory(), directoryHint: .isDirectory)
      .appending(component: "SwitchDiskImageTests-\(UUID().uuidString).d88")
    try Data(concatenated).write(to: url)
    return url
  }

  @Test("switchDiskImage: currentImageIndex が新 index に更新される")
  func switchUpdatesCurrentImageIndex() throws {
    let url = try writeMultiBankD88(banks: 3)
    defer { try? FileManager.default.removeItem(at: url) }

    let vm = EmulatorViewModel()
    vm.mountDisk(url: url, drive: -1)  // Mount 0&1

    // Initial state: drive 0 at imageIndex 0, drive 1 at imageIndex 1
    #expect(vm.drive0Info?.currentImageIndex == 0)
    #expect(vm.drive0Info?.imageCount == 3)

    vm.switchDiskImage(drive: 0, index: 2)
    #expect(vm.drive0Info?.currentImageIndex == 2)
    // sourceURL and the image count do not change
    #expect(vm.drive0Info?.imageCount == 3)
  }

  /// switchDiskImage must run **flushNow before updating the index**, or the
  /// bank that was dirty before the switch gets written back at the new index
  /// and corrupts a different disk. This pins the ordering down: the
  /// `currentImageIndex` observed when the writeBack callback fires must be the
  /// **old index, from before the switch**.
  @Test("switchDiskImage: 旧 index で flush してから新 index に切替える")
  func switchFlushesBeforeIndexUpdate() throws {
    let url = try writeMultiBankD88(banks: 3)
    defer { try? FileManager.default.removeItem(at: url) }

    let vm = EmulatorViewModel()
    vm.mountDisk(url: url, drive: -1)
    #expect(vm.drive0Info?.currentImageIndex == 0)

    // Swap writeBack for an observing closure that records
    // drive0Info.currentImageIndex as seen at fire time.
    var observedIndices: [Int] = []
    vm.diskWriteBackScheduler.writeBack = { [weak vm] drive in
      guard drive == 0, let vm else { return }
      if let idx = vm.drive0Info?.currentImageIndex {
        observedIndices.append(idx)
      }
    }

    // Schedule a write-back at the old index (0); the switch should flush it
    vm.diskWriteBackScheduler.schedule(drive: 0)
    vm.switchDiskImage(drive: 0, index: 2)

    // The flush runs first thing in switch, so the observed index is **0**, the old one
    #expect(observedIndices == [0])
    // After the switch, info carries the new index (2)
    #expect(vm.drive0Info?.currentImageIndex == 2)
  }

  /// A switch re-reads the file, so it must not run while the last write-back
  /// failed: the file is stale and the guest's writes would be replaced.
  @Test("switchDiskImage: 直前の書き戻しに失敗しているときは切り替えない")
  func switchRefusedAfterFailedWriteBack() throws {
    let url = try writeMultiBankD88(banks: 3)
    defer { try? FileManager.default.removeItem(at: url) }

    let vm = EmulatorViewModel()
    vm.mountDisk(url: url, drive: -1)
    vm.diskWriteBackFailed[0] = true
    vm.switchDiskImage(drive: 0, index: 2)
    #expect(vm.drive0Info?.currentImageIndex == 0)

    // A fresh mount starts clean, and the switch goes through.
    vm.diskWriteBackFailed[0] = false
    vm.switchDiskImage(drive: 0, index: 2)
    #expect(vm.drive0Info?.currentImageIndex == 2)
  }

  /// A write arriving right after the switch is written back at the new index.
  @Test("switchDiskImage: 切替後の dirty は新 index で書き戻される")
  func writeAfterSwitchUsesNewIndex() throws {
    let url = try writeMultiBankD88(banks: 3)
    defer { try? FileManager.default.removeItem(at: url) }

    let vm = EmulatorViewModel()
    vm.mountDisk(url: url, drive: -1)

    var observedIndices: [Int] = []
    vm.diskWriteBackScheduler.writeBack = { [weak vm] drive in
      guard drive == 0, let vm else { return }
      if let idx = vm.drive0Info?.currentImageIndex {
        observedIndices.append(idx)
      }
    }

    vm.switchDiskImage(drive: 0, index: 2)
    // Schedule a new write after the switch, then fire it with flushNow
    vm.diskWriteBackScheduler.schedule(drive: 0)
    vm.diskWriteBackScheduler.flushNow(drive: 0)

    #expect(observedIndices == [2])
  }
}

/// Mount 0&1 on an archive flattens the images of every entry into one list.
/// Write-back must still land in the entry's own cached file, at the image's
/// position inside that file — not at the index into the flat list.
@MainActor
struct FlattenedArchiveWriteBackTests {
  private func d88Bytes(banks: Int, namePrefix: String) -> [UInt8] {
    var out: [UInt8] = []
    for i in 0..<banks {
      var disk = D88Disk()
      disk.name = "\(namePrefix)\(i)"
      let bytes = disk.serialize() ?? []
      #expect(!bytes.isEmpty)
      out.append(contentsOf: bytes)
    }
    return out
  }

  @Test("フラット化した一覧の書き戻し先は、エントリのファイルとその中の位置")
  func targetsAreLocalToEachEntry() throws {
    let dir = URL(filePath: NSTemporaryDirectory(), directoryHint: .isDirectory)
      .appending(component: "FlattenedArchiveWriteBackTests-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: dir) }

    let a = ArchiveEntry(filename: "disk1.d88", data: Data(d88Bytes(banks: 1, namePrefix: "A")))
    let b = ArchiveEntry(filename: "disk2.d88", data: Data(d88Bytes(banks: 2, namePrefix: "B")))
    for e in [a, b] { try e.data.write(to: dir.appending(component: e.filename)) }

    let vm = EmulatorViewModel()
    let flattened = try #require(vm.makeFlattenedArchiveInfo(
      archiveURL: URL(filePath: "/tmp/x.zip"), entries: [a, b], cacheDir: dir,
      cache: DiskCacheManager.shared, fileName: "x", imageIndex: 0))
    let info = flattened.info
    #expect(flattened.images.count == 3)
    #expect(info.imageCount == 3)
    #expect(info.writeBackTarget.url?.lastPathComponent == "disk1.d88")
    #expect(info.writeBackTarget.localIndex == 0)

    // Drive 1 of Mount 0&1: flat index 1 is bank 0 of disk2.d88, not bank 1 of disk1.d88.
    let second = info.withImageIndex(1)
    #expect(second.writeBackTarget.url?.lastPathComponent == "disk2.d88")
    #expect(second.writeBackTarget.localIndex == 0)
    #expect(second.sourceURL == second.writeBackTarget.url)

    let third = info.withImageIndex(2)
    #expect(third.writeBackTarget.url?.lastPathComponent == "disk2.d88")
    #expect(third.writeBackTarget.localIndex == 1)

    // A save state of a flattened mount points at the archive, so restore can flatten again.
    #expect(info.savedSourceURL?.lastPathComponent == "x.zip")

    // Switching with the menu keeps `sourceURL` but must still resolve per image.
    var switched = info
    switched.currentImageIndex = 2
    #expect(switched.writeBackTarget.url?.lastPathComponent == "disk2.d88")
    #expect(switched.writeBackTarget.localIndex == 1)
  }

  @Test("単一ファイルの MountedDiskInfo は従来どおり sourceURL と通し番号")
  func plainInfoKeepsOldBehaviour() {
    let url = URL(filePath: "/tmp/a.d88")
    let info = MountedDiskInfo(sourceURL: url, archiveEntryName: nil, originArchiveURL: nil,
                               imageNames: ["a", "b"],
                               currentImageIndex: 1, fileName: "a", imageGroups: [])
    #expect(info.writeBackTarget.url == url)
    #expect(info.writeBackTarget.localIndex == 1)
  }
}

/// Disks swapped because the program asked for them (`DiskPrompt`).
@MainActor
struct SwapDisksTests {
  /// Images 0 and 1 of three, one in each drive.
  private func mounted() throws -> (EmulatorViewModel, URL) {
    var file: [UInt8] = []
    for i in 0..<3 {
      var disk = D88Disk()
      disk.name = "Disk \(i + 1)"
      file += try #require(disk.serialize())
    }
    let url = URL(filePath: NSTemporaryDirectory(), directoryHint: .isDirectory)
      .appending(component: "SwapDisks-\(UUID().uuidString).d88")
    try Data(file).write(to: url)
    let vm = EmulatorViewModel()
    vm.mountDisk(url: url, drive: -1)
    return (vm, url)
  }

  private func images(_ vm: EmulatorViewModel) -> [Int?] {
    [vm.drive0Info?.currentImageIndex, vm.drive1Info?.currentImageIndex]
  }

  @Test func onlyTheDriveAskedForChanges() throws {
    let (vm, url) = try mounted()
    defer { try? FileManager.default.removeItem(at: url) }
    let id = vm.drive0Info?.id
    vm.swapDisks(to: [1: 2])
    #expect(images(vm) == [0, 2])
    #expect(vm.drive1Name == "Disk 3")
    #expect(vm.drive0Info?.id == id)
  }

  @Test func aDiskIsNeverInBothDrives() throws {
    let (vm, url) = try mounted()
    defer { try? FileManager.default.removeItem(at: url) }
    vm.swapDisks(to: [0: 1])
    #expect(images(vm) == [0, 1])
  }

  @Test func aDiskOfAnotherFileStays() throws {
    let (vm, url) = try mounted()
    let (_, other) = try mounted()
    defer { for file in [url, other] { try? FileManager.default.removeItem(at: file) } }
    let info = try #require(vm.drive1Info)
    vm.drive1Info = MountedDiskInfo(
      sourceURL: other, archiveEntryName: nil, originArchiveURL: nil, imageNames: info.imageNames,
      currentImageIndex: 1, fileName: "Other", imageGroups: info.imageGroups)
    vm.swapDisks(to: [1: 2])
    #expect(images(vm) == [0, 1])
    vm.swapDisks(to: [0: 2])
    #expect(images(vm) == [2, 1])
  }

  /// The next disk would come without the protection.
  @Test func aDiskTheUserProtectedStays() throws {
    let (vm, url) = try mounted()
    defer { try? FileManager.default.removeItem(at: url) }
    vm.setWriteProtect(drive: 1, protected: true)
    vm.swapDisks(to: [1: 2])
    #expect(images(vm) == [0, 1])
    #expect(vm.drive1WriteProtected)
  }

  /// A user who changes a disk while the message is up knows better.
  @Test func changingADiskAnswersTheMessage() throws {
    let (vm, url) = try mounted()
    defer { try? FileManager.default.removeItem(at: url) }
    let t = ContinuousClock.now
    let screen = ScreenReading(sequence: 1, pixels: [], text: "", lines: [])
    vm.diskTimer.update(screen, at: t) { _ in [1: 1] }
    #expect(vm.diskTimer.due(at: t + .seconds(5)) == [1: 1])
    vm.switchDiskImage(drive: 1, index: 2)
    #expect(vm.diskTimer.due(at: t + .seconds(5)) == nil)
  }

  @Test func emptyDriveTakesTheDiskFromTheOtherDrivesFile() throws {
    let (vm, url) = try mounted()
    defer { try? FileManager.default.removeItem(at: url) }
    vm.ejectDisk(drive: 1)
    vm.swapDisks(to: [1: 1])
    #expect(images(vm) == [0, 1])
    #expect(vm.drive1Info?.id != vm.drive0Info?.id)
    #expect(vm.drive1Info?.writeBackTarget.url == url)
  }

  /// Drive 2's writes have to be in the file before drive 1 reads that disk.
  @Test func aDiskMovesToTheOtherDriveWithItsWrites() throws {
    let (vm, url) = try mounted()
    defer { try? FileManager.default.removeItem(at: url) }
    var saved: [[Int?]] = []
    vm.diskWriteBackScheduler.writeBack = { [weak vm] drive in
      if let vm, drive == 1 { saved.append(images(vm)) }
    }
    vm.diskWriteBackScheduler.schedule(drive: 1)
    vm.swapDisks(to: [0: 1, 1: 2])
    #expect(saved == [[0, 1]])
    #expect(images(vm) == [1, 2])
  }

  /// Half a swap would leave Disk 2 in both drives.
  @Test func bothDrivesAreSwappedOrNone() throws {
    let (vm, url) = try mounted()
    defer { try? FileManager.default.removeItem(at: url) }
    var disk = D88Disk()
    disk.name = "Disk 1"
    // Two images are left in the file.
    try Data(try #require(disk.serialize()) + #require(disk.serialize())).write(to: url)
    vm.swapDisks(to: [0: 1, 1: 2])
    #expect(images(vm) == [0, 1])
  }

  @Test func nothingIsSwappedAfterAFailedWrite() throws {
    let (vm, url) = try mounted()
    defer { try? FileManager.default.removeItem(at: url) }
    vm.diskWriteBackFailed[1] = true
    vm.swapDisks(to: [0: 2])
    #expect(images(vm) == [0, 1])
  }
}

/// A guest write lands in the emulator's copy of the disk. Switching images
/// must hand the drive what was written back, not the copy parsed at mount
/// time, or the next write-back overwrites the saved bank with it.
@MainActor
struct SwitchReadsWrittenBackImageTests {
  private func bank(name: String, fill: UInt8, dirty: Bool) -> D88Disk {
    var disk = D88Disk()
    disk.name = name
    var sector = D88Disk.Sector()
    sector.c = 0; sector.h = 0; sector.r = 1; sector.n = 1
    sector.sectorCount = 1
    sector.data = [UInt8](repeating: fill, count: 256)
    disk.tracks[0] = [sector]
    if dirty {
      _ = disk.writeSector(track: 0, c: 0, h: 0, r: 1,
                           data: [UInt8](repeating: 0xEE, count: 256))
    }
    return disk
  }

  @Test("書き戻したあと、別イメージへ切り替えて戻しても書き込みが残る")
  func switchBackKeepsWrittenData() throws {
    let url = URL(filePath: NSTemporaryDirectory(), directoryHint: .isDirectory)
      .appending(component: "WriteBackStale-\(UUID().uuidString).d88")
    defer { try? FileManager.default.removeItem(at: url) }
    var file: [UInt8] = []
    for i in 0..<2 {
      file += try #require(bank(name: "B\(i)", fill: 0x11, dirty: false).serialize())
    }
    try Data(file).write(to: url)

    let vm = EmulatorViewModel()
    vm.mountDisk(url: url, drive: -1)
    #expect(vm.drive0Info?.imageCount == 2)
    // The guest writes to the disk in drive 1 (internal 0).
    let written = bank(name: "B0", fill: 0x11, dirty: true)
    vm.emu.sync { s in
      // Ejecting first seats the disk at once; a swap waits for the door.
      s.pc88.ejectDisk(drive: 0)
      s.pc88.mountDisk(drive: 0, disk: written)
      // Mounting starts clean; the guest's own write is what flags the disk.
      s.pc88.markDiskDirty(drive: 0)
    }
    vm.performDiskWriteBack(drive: 0)
    let onDisk = try Data(contentsOf: url)
    #expect(onDisk.contains(0xEE))

    vm.switchDiskImage(drive: 0, index: 1)
    vm.switchDiskImage(drive: 0, index: 0)
    // What a switch hands to the drive is read back from the file.
    let info = try #require(vm.drive0Info)
    let remounted = try #require(vm.loadImage(info.source(at: 0)))
    #expect(remounted.readSector(track: 0, c: 0, h: 0, r: 1)?.first == 0xEE)
  }
}
