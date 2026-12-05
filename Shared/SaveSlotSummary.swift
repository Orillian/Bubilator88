import Foundation

/// What the desktop widget shows for one save state: its thumbnail, the game
/// it belongs to and when it was saved.
///
/// Read with `SaveStateFileAccess`, so a slot costs its header, section table
/// and two small sections rather than the whole 0.5–3 MB file. Kept free of
/// app state so the widget extension can compile it.
struct SaveSlotSummary {
  /// The slot number, or nil for the state written at the last quit.
  let slot: Int?
  let gameName: String?
  let date: Date
  /// 320×200 PNG.
  let thumbnail: Data?

  /// `~/Library/Application Support/Bubilator88/SaveStates/` in the real
  /// home, so it resolves the same from the app and from a sandboxed
  /// extension.
  static var directory: URL {
    BIOSFiles.directory.appending(component: "SaveStates", directoryHint: .isDirectory)
  }

  /// The number of numbered slots. The app's `SaveSlotList.count` is this.
  static let slotCount = 30

  static func slotURL(_ slot: Int, in directory: URL = directory) -> URL {
    directory.appending(component: "slot_\(slot).b88s")
  }

  static func resumeURL(in directory: URL = directory) -> URL {
    directory.appending(component: "resume.b88s")
  }

  /// The state saved at the last quit: the game that was played last.
  static func resume(in directory: URL = directory) -> SaveSlotSummary? {
    read(resumeURL(in: directory), slot: nil)
  }

  /// The most recently saved slots, newest first, whatever game they hold.
  ///
  /// Ordered by modification date, as the app's slot picker orders "Recent".
  static func recentSlots(limit: Int, in directory: URL = directory) -> [SaveSlotSummary] {
    let dated: [(slot: Int, url: URL, date: Date)] = (1...slotCount).compactMap { slot in
      let url = slotURL(slot, in: directory)
      guard let date = modificationDate(url) else { return nil }
      return (slot, url, date)
    }
    return dated
      .sorted { $0.date != $1.date ? $0.date > $1.date : $0.slot < $1.slot }
      .prefix(limit)
      .compactMap { read($0.url, slot: $0.slot) }
  }

  /// The subset of the app's `SaveMeta` (the `AMTA` section) the widget needs.
  /// `SaveMeta` itself belongs to the app target.
  private struct Meta: Decodable {
    var bootMode: String?
    var drive0Name: String?
    var drive0FileName: String?
    var cdName: String?
    var tapeName: String?
  }

  private static func read(_ url: URL, slot: Int?) -> SaveSlotSummary? {
    guard let date = modificationDate(url) else { return nil }
    // Slots saved before `AMTA` and `THMB` moved into the file keep them in
    // sidecar files next to it.
    let metaData = SaveStateFileAccess.readSection(SaveStateFileAccess.appMetaTag, from: url)
      ?? (try? Data(contentsOf: url.deletingPathExtension().appendingPathExtension("meta.json")))
    let thumbnail = SaveStateFileAccess.readSection(SaveStateFileAccess.thumbnailTag, from: url)
      ?? (try? Data(contentsOf: url.deletingPathExtension().appendingPathExtension("thumb.png")))
    let meta = metaData.flatMap { try? JSONDecoder().decode(Meta.self, from: $0) }
    return SaveSlotSummary(slot: slot, gameName: meta.flatMap(gameName), date: date,
                           thumbnail: thumbnail)
  }

  /// The medium the state booted, in the order the app names it for
  /// Discord (`bootedMediaName`): the CD, then drive 0's file name without its
  /// extension, then the tape. A state with none is named by its BASIC mode.
  private static func gameName(_ meta: Meta) -> String? {
    if let cd = meta.cdName, !cd.isEmpty { return cd }
    let disk = meta.drive0FileName ?? (meta.drive0Name == "Empty" ? nil : meta.drive0Name)
    if let disk, !disk.isEmpty {
      let stem = (disk as NSString).deletingPathExtension
      return stem.isEmpty ? disk : stem
    }
    if let tape = meta.tapeName, !tape.isEmpty { return tape }
    return meta.bootMode == "Custom" ? nil : meta.bootMode
  }

  private static func modificationDate(_ url: URL) -> Date? {
    (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
  }
}
