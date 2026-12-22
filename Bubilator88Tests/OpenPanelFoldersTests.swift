import Foundation
import Testing
@testable import Bubilator88

@MainActor
struct OpenPanelFoldersTests {

  /// Runs `body` with empty defaults and two existing folders.
  private func withFixture(_ body: (UserDefaults, URL, URL) throws -> Void) throws {
    let suite = "OpenPanelFoldersTests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    let root = FileManager.default.temporaryDirectory.appending(component: suite)
    let games = root.appending(component: "Games")
    let other = root.appending(component: "Other")
    for folder in [games, other] {
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    defer {
      defaults.removePersistentDomain(forName: suite)
      try? FileManager.default.removeItem(at: root)
    }
    try body(defaults, games, other)
  }

  @Test("The chosen file's folder survives a relaunch")
  func persists() throws {
    try withFixture { defaults, games, _ in
      let folders = OpenPanelFolders(defaults: defaults)
      #expect(folders.folder(for: .disk) == nil)
      folders.remember(file: games.appending(component: "a.d88"), for: .disk)
      #expect(OpenPanelFolders(defaults: defaults).folder(for: .disk)?.path == games.path)
    }
  }

  @Test("A kind without a folder starts in the disk folder, and kinds stay separate")
  func separateKinds() throws {
    try withFixture { defaults, games, other in
      let folders = OpenPanelFolders(defaults: defaults)
      folders.remember(file: games.appending(component: "a.d88"), for: .disk)
      #expect(folders.folder(for: .cheat)?.path == games.path)
      folders.remember(file: other.appending(component: "a.pat"), for: .cheat)
      #expect(folders.folder(for: .cheat)?.path == other.path)
      #expect(folders.folder(for: .disk)?.path == games.path)
    }
  }

  @Test("A missing folder is skipped, and used again once it is back")
  func missingFolder() throws {
    try withFixture { defaults, games, _ in
      let folders = OpenPanelFolders(defaults: defaults)
      folders.remember(file: games.appending(component: "a.d88"), for: .disk)
      try FileManager.default.removeItem(at: games)
      #expect(folders.folder(for: .disk) == nil)
      try FileManager.default.createDirectory(at: games, withIntermediateDirectories: true)
      #expect(folders.folder(for: .disk)?.path == games.path)
    }
  }
}
