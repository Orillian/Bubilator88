import AppKit

/// The save-state files on disk: where they live, and what the menus and the
/// slot picker read back from them without loading a machine.
///
/// Holds no machine and no view-model state, so tests point it at a temporary
/// folder. Serializing and restoring the machine stay on the view model
/// (`writeSaveState`, `applySaveState`), behind the emulation queue.
///
/// The folder and file names are the ones the desktop widget reads
/// (`SaveSlotSummary`), so both look in the same place.
struct SaveStateStore {
  /// `SaveStates/` under the app's support folder.
  let directory: URL

  init(directory: URL = SaveSlotSummary.directory) {
    self.directory = directory
  }

  // MARK: Paths

  func slotURL(_ slot: Int) -> URL {
    SaveSlotSummary.slotURL(slot, in: directory)
  }

  var quickSaveURL: URL {
    directory.appending(component: "quicksave.b88s")
  }

  /// Written on every quit; see `EmulatorViewModel.saveResumeState()`.
  var resumeURL: URL {
    SaveSlotSummary.resumeURL(in: directory)
  }

  /// Where the widget's `resume` keeps the machine it replaces until the load
  /// has worked (`EmulatorViewModel.swapResumeState()`).
  var resumeSwapURL: URL {
    directory.appending(component: "resume.swap.b88s")
  }

  // MARK: Reading

  /// The file's modification date, or nil when there is no file.
  func modificationDate(_ url: URL) -> Date? {
    (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
  }

  func exists(_ url: URL) -> Bool {
    FileManager.default.fileExists(atPath: url.path)
  }

  /// App metadata for a state file: from the `AMTA` section when present,
  /// otherwise from the sidecar JSON written by builds before the section
  /// existed. States saved by those builds must keep loading correctly.
  func meta(for url: URL) -> SaveMeta? {
    let data = SaveStateFileAccess.readSection(SaveStateFileAccess.appMetaTag, from: url)
      ?? (try? Data(contentsOf: Self.sidecar(url, "meta.json")))
    guard let data else { return nil }
    return try? JSONDecoder().decode(SaveMeta.self, from: data)
  }

  /// Thumbnail PNG for a state file, with the same in-file-then-sidecar order.
  func thumbnail(for url: URL) -> Data? {
    SaveStateFileAccess.readSection(SaveStateFileAccess.thumbnailTag, from: url)
      ?? (try? Data(contentsOf: Self.sidecar(url, "thumb.png")))
  }

  /// Sidecar files, read-only: saves stopped writing these once `AMTA` and
  /// `THMB` went inside the `.b88s`. Slots written by older builds still
  /// have them.
  private static func sidecar(_ url: URL, _ pathExtension: String) -> URL {
    url.deletingPathExtension().appendingPathExtension(pathExtension)
  }

  // MARK: What the menus show

  /// Every slot with its date and disk names, read from the state files once
  /// so the picker can filter and sort without touching the disk again.
  func slotEntries() -> [SaveSlotEntry] {
    SaveSlotList.slots.map { slot in
      let url = slotURL(slot)
      guard let modified = modificationDate(url) else {
        return SaveSlotEntry(slot: slot, modified: nil, diskNames: [])
      }
      return SaveSlotEntry(slot: slot, modified: modified, diskNames: Self.diskNames(meta(for: url)))
    }
  }

  /// The line under Quick Load in the Control menu: "MM/dd HH:mm — disk —
  /// disk", or empty when there is no quick save.
  func quickSaveInfo() -> String {
    guard let date = modificationDate(quickSaveURL) else { return "" }
    let parts = [DateFormatter.stable(pattern: "MM/dd HH:mm").string(from: date)]
      + Self.diskNames(meta(for: quickSaveURL))
    return parts.joined(separator: " — ")
  }

  /// The mounted files of drives 0 and 1, each by its file name or else the
  /// name the drive showed, without empties or a repeat.
  static func diskNames(_ meta: SaveMeta?) -> [String] {
    var names: [String] = []
    for name in [meta?.drive0FileName ?? meta?.drive0Name, meta?.drive1FileName ?? meta?.drive1Name] {
      if let name, !name.isEmpty, !names.contains(name) { names.append(name) }
    }
    return names
  }

  // MARK: Writing

  /// The thumbnail a save carries: `frame` (640×400 RGBA, as the loop draws
  /// it) scaled to 320×200 and encoded as PNG.
  static func thumbnailPNG(fromFrame frame: [UInt8]) -> Data? {
    let srcWidth = 640
    let srcHeight = 400
    guard frame.count == srcWidth * srcHeight * 4,
          let dataProvider = CGDataProvider(data: Data(frame) as CFData),
          let fullImage = CGImage(
            width: srcWidth, height: srcHeight,
            bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: srcWidth * 4,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: dataProvider,
            decode: nil, shouldInterpolate: true,
            intent: .defaultIntent
          ) else { return nil }
    let thumbWidth = 320
    let thumbHeight = 200
    guard let ctx = CGContext(
      data: nil, width: thumbWidth, height: thumbHeight,
      bitsPerComponent: 8, bytesPerRow: thumbWidth * 4,
      space: CGColorSpaceCreateDeviceRGB(),
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else { return nil }
    ctx.interpolationQuality = .medium
    ctx.draw(fullImage, in: CGRect(x: 0, y: 0, width: thumbWidth, height: thumbHeight))
    guard let thumbImage = ctx.makeImage() else { return nil }
    return NSBitmapImageRep(cgImage: thumbImage).representation(using: .png, properties: [:])
  }
}
