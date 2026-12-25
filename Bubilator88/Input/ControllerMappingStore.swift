import Foundation

/// The controller buttons mapped for one game, over the shared mapping.
///
/// Only the buttons changed for the game are kept, so the others follow the
/// shared mapping (`Settings.controllerMappings`). They hold for every kind of
/// controller: `ControllerButton` names a button by its position.
struct GameButtonMapping: Codable, Equatable {
  /// The game's `GameFile.name`.
  var diskFile: String
  /// By `ControllerButton.rawValue`. `.none` leaves the button without a key;
  /// a button that is absent follows the shared mapping.
  var buttons: [String: ButtonAction]
}

/// Controller mappings of single games, persisted as one JSON file written on
/// every change.
@Observable
final class ControllerMappingStore {
  static let shared = ControllerMappingStore(fileURL: .appSupportFile("ControllerMappings.json"))

  private(set) var games: [GameButtonMapping] = []
  private let file: JSONFile<StoredFile>

  init(fileURL: URL) {
    file = JSONFile(url: fileURL)
    games = file.load()?.games ?? []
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
    games.firstIndex { GameFile.sameName($0.diskFile, diskFile) }
  }

  // MARK: - Persistence

  private struct StoredFile: Codable {
    var games: [GameButtonMapping]
  }

  private func save() {
    file.save(StoredFile(games: games))
  }
}
