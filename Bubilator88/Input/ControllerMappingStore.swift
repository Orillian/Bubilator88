import Foundation
import Logging

/// The controller buttons mapped for one game, over the shared mapping.
///
/// Only the buttons changed for the game are kept, so the others follow the
/// shared mapping (`Settings.controllerMappings`). They hold for every kind of
/// controller: `ControllerButton` names a button by its position.
struct GameButtonMapping: Codable, Equatable {
  /// The file the game boots from (`EmulatorViewModel.bootDiskFile`). Not the
  /// path, which changes when the file moves, nor a hash of the contents,
  /// which write-back changes.
  var diskFile: String
  /// By `ControllerButton.rawValue`. `.none` leaves the button without a key;
  /// a button that is absent follows the shared mapping.
  var buttons: [String: ButtonAction]
}

/// Controller mappings of single games, persisted as one JSON file written on
/// every change.
@Observable
final class ControllerMappingStore {
  static let shared = ControllerMappingStore(fileURL: defaultFileURL)

  private static let log = Logger(label: "App.ControllerMappings")

  /// `~/Library/Application Support/Bubilator88/ControllerMappings.json`
  static var defaultFileURL: URL {
    FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("Bubilator88", isDirectory: true)
      .appendingPathComponent("ControllerMappings.json")
  }

  private(set) var games: [GameButtonMapping] = []
  private let fileURL: URL

  init(fileURL: URL) {
    self.fileURL = fileURL
    load()
  }

  /// The buttons mapped for the game on `diskFile`; empty when it has none.
  func buttons(for diskFile: String?) -> [String: ButtonAction] {
    diskFile.flatMap(index(of:)).map { games[$0].buttons } ?? [:]
  }

  func setAction(_ action: ButtonAction, for button: ControllerButton, diskFile: String) {
    if let i = index(of: diskFile) {
      games[i].buttons[button.rawValue] = action
    } else {
      games.append(GameButtonMapping(diskFile: diskFile, buttons: [button.rawValue: action]))
    }
    save()
  }

  /// Let `button` follow the shared mapping again. A game with no buttons left
  /// is dropped.
  func removeAction(for button: ControllerButton, diskFile: String) {
    guard let i = index(of: diskFile) else { return }
    games[i].buttons[button.rawValue] = nil
    if games[i].buttons.isEmpty { games.remove(at: i) }
    save()
  }

  func removeGame(diskFile: String) {
    guard let i = index(of: diskFile) else { return }
    games.remove(at: i)
    save()
  }

  private func index(of diskFile: String) -> Int? {
    games.firstIndex { CheatSet.sameFile($0.diskFile, diskFile) }
  }

  // MARK: - Persistence

  private struct StoredFile: Codable {
    var games: [GameButtonMapping]
  }

  private func load() {
    guard let data = try? Data(contentsOf: fileURL) else { return }
    do {
      games = try JSONDecoder().decode(StoredFile.self, from: data).games
    } catch {
      Self.log.error("Failed to read \(fileURL.path): \(error)")
    }
  }

  private func save() {
    do {
      try FileManager.default.createDirectory(
        at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
      let encoder = JSONEncoder()
      encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
      try encoder.encode(StoredFile(games: games)).write(to: fileURL, options: .atomic)
    } catch {
      Self.log.error("Failed to write \(fileURL.path): \(error)")
    }
  }
}
