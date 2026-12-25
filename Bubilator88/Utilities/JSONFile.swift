import Foundation
import Logging

/// A small JSON file read once and rewritten whole on every change, for the
/// stores of the user's own data (`CheatStore`, `ClickZoneStore`,
/// `ControllerMappingStore`).
struct JSONFile<Contents: Codable> {
  let url: URL

  /// The contents, or nil when there is no file or it cannot be read. One that
  /// cannot be read is moved aside, so that the next `save` does not write
  /// over the user's data.
  func load() -> Contents? {
    guard FileManager.default.fileExists(atPath: url.path) else { return nil }
    do {
      return try JSONDecoder().decode(Contents.self, from: Data(contentsOf: url))
    } catch {
      jsonFileLog.error("Failed to read \(url.path): \(error)")
      let aside = url.deletingPathExtension()
        .appendingPathExtension("unreadable-\(Int(Date.now.timeIntervalSince1970)).json")
      do {
        try FileManager.default.moveItem(at: url, to: aside)
      } catch {
        jsonFileLog.error("Failed to move \(url.path) aside: \(error)")
      }
      return nil
    }
  }

  func save(_ contents: Contents) {
    do {
      try FileManager.default.createDirectory(
        at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
      try encoder.encode(contents).write(to: url, options: .atomic)
    } catch {
      jsonFileLog.error("Failed to write \(url.path): \(error)")
    }
  }
}

/// Outside `JSONFile`: a generic type cannot hold a static property.
private let jsonFileLog = Logger(label: "App.JSONFile")

extension URL {
  /// `~/Library/Application Support/Bubilator88/<name>`
  static func appSupportFile(_ name: String) -> URL {
    applicationSupportDirectory
      .appending(component: "Bubilator88", directoryHint: .isDirectory)
      .appending(component: name)
  }
}
