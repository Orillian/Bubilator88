import Bubilator88Core
import Foundation
import Logging

/// An imported `.pat` file and the games it is for.
///
/// The file's text is kept rather than its path, so the codes survive the file
/// moving or being deleted.
nonisolated struct CheatSet: Codable, Equatable, Identifiable, Sendable {
  var id = UUID()
  /// The imported file's name, shown as the menu's heading.
  var name: String
  var text: String
  /// The names of the games (`GameFile.name`) this set applies to. Up to 1.8.0
  /// it got the files in both drives.
  var diskFiles: [String]
  /// Indices of the groups switched on, remembered across launches.
  var enabledGroups: Set<Int> = []
  /// The title of the bundled preset this set was made from, if any. Such a
  /// set follows the bundle: `CheatStore` replaces its text when the preset
  /// changes.
  var preset: String?
}

/// A game's codes bundled with the app, in `.pat` form.
nonisolated struct CheatPreset: Codable, Equatable, Sendable {
  var title: String
  var text: String
}

/// Imported cheat files, persisted as one JSON file written on every change.
///
/// The bundled presets (`CheatPresets.json`, generated from KAJA's list by
/// `scripts/par_list_to_presets.py`) are offered for the user to pick: disk
/// file names differ from copy to copy, so a preset cannot find its game by
/// itself. Picking one copies it into a set like an imported file, which
/// remembers the preset and takes its text again on load whenever a newer
/// bundle has changed it.
@Observable
final class CheatStore {
  static let shared = CheatStore(fileURL: .appSupportFile("Cheats.json"), presets: bundledPresets())

  private static let log = Logger(label: "App.Cheats")

  /// The presets in `CheatPresets.json`, sorted by title.
  static func bundledPresets() -> [CheatPreset] {
    guard let url = Bundle.main.url(forResource: "CheatPresets", withExtension: "json") else {
      log.error("CheatPresets.json is missing from the bundle")
      return []
    }
    struct File: Decodable { var presets: [CheatPreset] }
    do {
      return try JSONDecoder().decode(File.self, from: Data(contentsOf: url)).presets
        .sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    } catch {
      log.error("Failed to read CheatPresets.json: \(error)")
      return []
    }
  }

  let presets: [CheatPreset]
  private(set) var sets: [CheatSet] = []
  /// Parsed groups by set, so menus do not reparse on every redraw.
  @ObservationIgnored private var parsed: [UUID: [PATGroup]] = [:]
  private let file: JSONFile<StoredFile>

  init(fileURL: URL, presets: [CheatPreset] = []) {
    file = JSONFile(url: fileURL)
    self.presets = presets
    sets = file.load()?.sets ?? []
    if followPresets() { save() }
  }

  /// The set of `game`.
  func set(for game: GameFile) -> CheatSet? {
    game.names.lazy.compactMap { name in
      self.sets.first { $0.diskFiles.contains { GameFile.sameName($0, name) } }
    }.first
  }

  func groups(of set: CheatSet) -> [PATGroup] {
    if let cached = parsed[set.id] { return cached }
    let groups = PATFile.parse(set.text)
    parsed[set.id] = groups
    return groups
  }

  /// The `;` comment lines at the top of the file, before any group or code:
  /// notes about the whole game. Group notes are in `PATGroup.notes`.
  func notes(of set: CheatSet) -> [String] {
    var notes: [String] = []
    for line in set.text.split(whereSeparator: \.isNewline) {
      guard line.hasPrefix(";") else { break }
      let note = line.dropFirst().trimmingCharacters(in: .whitespaces)
      if !note.isEmpty { notes.append(note) }
    }
    return notes
  }

  /// The codes of the groups switched on, in group order.
  func enabledCodes(of set: CheatSet) -> [[PATCode]] {
    groups(of: set).enumerated()
      .filter { set.enabledGroups.contains($0.offset) }
      .map(\.element.codes)
  }

  /// Add a set for `game`, all its groups off. The game leaves whatever set it
  /// had, and a set left with no games is dropped.
  @discardableResult
  func importSet(name: String, text: String, for game: GameFile, preset: String? = nil) -> CheatSet {
    for i in sets.indices {
      sets[i].diskFiles.removeAll(where: game.matches)
    }
    sets.removeAll { $0.diskFiles.isEmpty }
    let set = CheatSet(name: name, text: text, diskFiles: [game.name], preset: preset)
    sets.append(set)
    prune()
    save()
    return set
  }

  func setGroup(_ index: Int, enabled: Bool, in id: UUID) {
    guard let i = sets.firstIndex(where: { $0.id == id }) else { return }
    if enabled {
      sets[i].enabledGroups.insert(index)
    } else {
      sets[i].enabledGroups.remove(index)
    }
    save()
  }

  func disableAll(in id: UUID) {
    guard let i = sets.firstIndex(where: { $0.id == id }) else { return }
    sets[i].enabledGroups.removeAll()
    save()
  }

  private func prune() {
    let ids = Set(sets.map(\.id))
    parsed = parsed.filter { ids.contains($0.key) }
  }

  // MARK: - Persistence

  private struct StoredFile: Codable {
    var sets: [CheatSet]
  }

  /// Bring sets made from a preset up to the bundled text. Groups stay on
  /// where a group of the same name survives. Returns whether anything
  /// changed.
  private func followPresets() -> Bool {
    var changed = false
    for i in sets.indices {
      // Sets saved before `preset` existed: a preset's title and its credit
      // line identify them.
      if sets[i].preset == nil, sets[i].text.contains("; 出典: KAJA"),
         presets.contains(where: { $0.title == sets[i].name })
      {
        sets[i].preset = sets[i].name
        changed = true
      }
      guard let title = sets[i].preset,
            let preset = presets.first(where: { $0.title == title }),
            preset.text != sets[i].text
      else { continue }
      let old = PATFile.parse(sets[i].text)
      let enabledNames = Set(sets[i].enabledGroups.filter(old.indices.contains).map { old[$0].name })
      let new = PATFile.parse(preset.text)
      sets[i].text = preset.text
      sets[i].enabledGroups = Set(new.indices.filter { enabledNames.contains(new[$0].name) })
      changed = true
    }
    return changed
  }

  private func save() {
    file.save(StoredFile(sets: sets))
  }
}
