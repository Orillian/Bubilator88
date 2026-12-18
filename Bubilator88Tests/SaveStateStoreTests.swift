import AppKit
import Testing
import Bubilator88Core
@testable import Bubilator88

/// The save-state files, in a temporary folder: never the user's
/// `SaveStates/`.
@MainActor
struct SaveStateStoreTests {

  /// A fresh, empty folder for one test.
  private static func makeStore() throws -> SaveStateStore {
    let dir = FileManager.default.temporaryDirectory
      .appending(component: "SaveStateStoreTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return SaveStateStore(directory: dir)
  }

  private static func meta(drive0File: String? = nil, drive0Name: String? = nil,
                           drive1File: String? = nil, drive1Name: String? = nil) -> SaveMeta {
    SaveMeta(bootMode: "N88-BASIC V2", clock8MHz: false,
             drive0Name: drive0Name, drive1Name: drive1Name,
             drive0FileName: drive0File, drive1FileName: drive1File)
  }

  /// A state file with `AMTA` (and `THMB` when given) inside, as saves write it.
  private static func writeState(_ url: URL, meta: SaveMeta?, thumbnail: [UInt8]? = nil) throws {
    var sections: [(tag: UInt32, data: [UInt8])] = []
    if let meta {
      sections.append((tag: SaveStateFileAccess.appMetaTag, data: Array(try JSONEncoder().encode(meta))))
    }
    let bytes = PC88().createSaveState(thumbnail: thumbnail, extraSections: sections)
    try Data(bytes).write(to: url)
  }

  private static func setDate(_ url: URL, _ date: Date) throws {
    try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
  }

  // MARK: Paths

  @Test func pathsAreTheOnesTheWidgetReads() throws {
    let store = try Self.makeStore()
    let dir = store.directory
    #expect(store.slotURL(3) == dir.appending(component: "slot_3.b88s"))
    #expect(store.slotURL(3) == SaveSlotSummary.slotURL(3, in: dir))
    #expect(store.quickSaveURL == dir.appending(component: "quicksave.b88s"))
    #expect(store.resumeURL == SaveSlotSummary.resumeURL(in: dir))
    #expect(store.resumeSwapURL == dir.appending(component: "resume.swap.b88s"))
  }

  @Test func defaultFolderIsTheWidgets() {
    #expect(SaveStateStore().directory == SaveSlotSummary.directory)
  }

  // MARK: Reading

  @Test func readsMetaAndThumbnailFromInsideTheFile() throws {
    let store = try Self.makeStore()
    let url = store.slotURL(1)
    try Self.writeState(url, meta: Self.meta(drive0File: "Game.d88"), thumbnail: [1, 2, 3])
    #expect(store.meta(for: url)?.drive0FileName == "Game.d88")
    #expect(store.thumbnail(for: url) == Data([1, 2, 3]))
  }

  /// Slots saved before `AMTA` and `THMB` existed keep them next to the file.
  @Test func fallsBackToSidecarsOfOlderSaves() throws {
    let store = try Self.makeStore()
    let url = store.slotURL(2)
    try Self.writeState(url, meta: nil)
    try JSONEncoder().encode(Self.meta(drive0File: "Old.d88"))
      .write(to: store.directory.appending(component: "slot_2.meta.json"))
    try Data([9, 9]).write(to: store.directory.appending(component: "slot_2.thumb.png"))
    #expect(store.meta(for: url)?.drive0FileName == "Old.d88")
    #expect(store.thumbnail(for: url) == Data([9, 9]))
  }

  @Test func theFileWinsOverASidecar() throws {
    let store = try Self.makeStore()
    let url = store.slotURL(4)
    try Self.writeState(url, meta: Self.meta(drive0File: "New.d88"))
    try JSONEncoder().encode(Self.meta(drive0File: "Old.d88"))
      .write(to: store.directory.appending(component: "slot_4.meta.json"))
    #expect(store.meta(for: url)?.drive0FileName == "New.d88")
  }

  @Test func missingFileReadsAsNothing() throws {
    let store = try Self.makeStore()
    let url = store.slotURL(5)
    #expect(!store.exists(url))
    #expect(store.modificationDate(url) == nil)
    #expect(store.meta(for: url) == nil)
    #expect(store.thumbnail(for: url) == nil)
  }

  // MARK: What the menus show

  /// The file name when there is one, else the name the drive showed; empty
  /// names and a second drive holding the same file are left out.
  @Test func diskNamesPreferTheFileNameAndDropRepeats() {
    #expect(SaveStateStore.diskNames(nil) == [])
    #expect(SaveStateStore.diskNames(Self.meta(drive0File: "A.d88", drive0Name: "A")) == ["A.d88"])
    #expect(SaveStateStore.diskNames(Self.meta(drive0Name: "Shown")) == ["Shown"])
    #expect(SaveStateStore.diskNames(Self.meta(drive0File: "A.d88", drive1File: "A.d88")) == ["A.d88"])
    #expect(SaveStateStore.diskNames(Self.meta(drive0File: "", drive1File: "B.d88")) == ["B.d88"])
    #expect(SaveStateStore.diskNames(Self.meta(drive0File: "A.d88", drive1Name: "B")) == ["A.d88", "B"])
  }

  @Test func slotEntriesCoverEverySlot() throws {
    let store = try Self.makeStore()
    let date = Date(timeIntervalSince1970: 1_800_000_000)
    try Self.writeState(store.slotURL(2), meta: Self.meta(drive0File: "A.d88", drive1File: "B.d88"))
    try Self.setDate(store.slotURL(2), date)

    let entries = store.slotEntries()
    #expect(entries.map(\.slot) == Array(SaveSlotList.slots))
    #expect(entries[1] == SaveSlotEntry(slot: 2, modified: date, diskNames: ["A.d88", "B.d88"]))
    #expect(entries.filter { !$0.isEmpty }.map(\.slot) == [2])
  }

  @Test func quickSaveInfoIsDateThenDisks() throws {
    let store = try Self.makeStore()
    #expect(store.quickSaveInfo() == "")

    try Self.writeState(store.quickSaveURL, meta: Self.meta(drive0File: "A.d88", drive1Name: "B"))
    let date = try #require(DateFormatter.stable(pattern: "yyyy-MM-dd HH:mm").date(from: "2026-03-04 05:06"))
    try Self.setDate(store.quickSaveURL, date)
    #expect(store.quickSaveInfo() == "\(date.formatted(.slotDate)) — A.d88 — B")
  }

  @Test func quickSaveInfoWithoutMetaIsTheDate() throws {
    let store = try Self.makeStore()
    try Self.writeState(store.quickSaveURL, meta: nil)
    let date = try #require(DateFormatter.stable(pattern: "yyyy-MM-dd HH:mm").date(from: "2026-12-31 23:59"))
    try Self.setDate(store.quickSaveURL, date)
    #expect(store.quickSaveInfo() == date.formatted(.slotDate))
  }

  // MARK: Thumbnail

  @Test func thumbnailIsAHalfSizePNG() throws {
    let frame = [UInt8](repeating: 0x80, count: 640 * 400 * 4)
    let png = try #require(SaveStateStore.thumbnailPNG(fromFrame: frame))
    let rep = try #require(NSBitmapImageRep(data: png))
    #expect(rep.pixelsWide == 320)
    #expect(rep.pixelsHigh == 200)
  }

  @Test func thumbnailOfAShortFrameIsNil() {
    #expect(SaveStateStore.thumbnailPNG(fromFrame: [0, 0, 0, 0]) == nil)
  }
}
