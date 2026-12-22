import Foundation
import Observation

/// The folder last used in each kind of open panel, kept across launches.
///
/// Left to itself, an open panel may start in a folder that was last visited
/// from another app. Every panel is therefore given its starting folder.
@Observable
final class OpenPanelFolders {
  static let shared = OpenPanelFolders()

  /// What a panel opens. Each kind has its own folder, so that importing a
  /// cheat file does not move the disk panel away from the games.
  /// The raw values are part of the UserDefaults keys.
  enum Kind: String, CaseIterable {
    case disk, tape, cd, memoryImage, cheat, script, clickZoneLayout
  }

  @ObservationIgnored private let defaults: UserDefaults
  private var paths: [Kind: String] = [:]

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    for kind in Kind.allCases {
      paths[kind] = defaults.string(forKey: Self.key(kind))
    }
  }

  private static func key(_ kind: Kind) -> String { "openPanelFolder.\(kind.rawValue)" }

  /// Where the panel should start: the kind's own folder, else the disk
  /// panel's, else nil for the system's choice. A folder that is missing now
  /// is passed over but not forgotten: its volume may only be unmounted.
  ///
  /// This touches the disk, which can block on a dead network share. In a view
  /// body, call it only while the panel is being shown.
  func folder(for kind: Kind) -> URL? {
    [paths[kind], paths[.disk]].lazy
      .compactMap { $0 }
      .map { URL(filePath: $0, directoryHint: .isDirectory) }
      .first { url in
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory)
          && isDirectory.boolValue
      }
  }

  /// Record the folder of a file chosen in the panel.
  func remember(file url: URL, for kind: Kind) {
    let path = url.deletingLastPathComponent().path
    paths[kind] = path
    defaults.set(path, forKey: Self.key(kind))
  }
}
