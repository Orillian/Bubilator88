import Foundation

/// The game the machine runs, as far as the settings kept per game go: control
/// zones, cheats and controller mappings. It is the medium the machine booted
/// from (`EmulatorViewModel.game`), so a disk swapped in mid-game changes
/// nothing.
///
/// A game goes by its file's name. Not the path, which changes when the file
/// moves, nor a hash of the contents, which write-back changes.
nonisolated struct GameFile: Equatable, Sendable {
  /// The name of the disk or CD image, or of the archive a disk came from.
  var name: String
  /// The name of the cached copy, for an archive's disk that a save state
  /// brought back as that copy alone. Control zones and cheats set up in such
  /// a session were saved under it up to 1.8.0.
  var copyName: String?

  /// The names to look settings up by, in order.
  var names: [String] { [name] + [copyName].compactMap { $0 } }

  /// Whether `file` is one of this game's names.
  func matches(_ file: String) -> Bool {
    names.contains { Self.sameName($0, file) }
  }

  /// Names match ignoring letter case and Unicode normalization: macOS hands
  /// back decomposed (NFD) names for some volumes, and the same file copied
  /// elsewhere may differ only in case.
  static func sameName(_ a: String, _ b: String) -> Bool {
    a.precomposedStringWithCanonicalMapping.lowercased()
      == b.precomposedStringWithCanonicalMapping.lowercased()
  }
}

extension MountedDiskInfo {
  /// The game this disk boots.
  func gameFile(cache: DiskCacheManager = .shared) -> GameFile {
    if let originArchiveURL { return GameFile(name: originArchiveURL.lastPathComponent) }
    guard let url = sourceURL ?? missingSourceURL else { return GameFile(name: fileName) }
    guard let archive = cache.originalArchivePath(forCachedFile: url) else {
      return GameFile(name: url.lastPathComponent)
    }
    return GameFile(name: URL(filePath: archive).lastPathComponent, copyName: url.lastPathComponent)
  }
}
