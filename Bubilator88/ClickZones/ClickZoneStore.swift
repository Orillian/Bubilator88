import Foundation
import Logging

/// Control-zone layouts and which game uses which.
///
/// Presets are bundled and read-only; changing one means duplicating it into a
/// user layout. User layouts and the assignments are persisted as one
/// JSON file, written on every change: the file is small and changes come from
/// discrete editor actions, not a stream.
@Observable
final class ClickZoneStore {
  static let shared = ClickZoneStore(fileURL: .appSupportFile("ClickZones.json"), presets: bundledPresets())

  private static let log = Logger(label: "App.ClickZones")

  /// The presets in `ClickZonePresets.json`, in file order.
  static func bundledPresets() -> [ClickZoneLayout] {
    guard let url = Bundle.main.url(forResource: "ClickZonePresets", withExtension: "json") else {
      log.error("ClickZonePresets.json is missing from the bundle")
      return []
    }
    do {
      return try JSONDecoder().decode([ClickZoneLayout].self, from: Data(contentsOf: url))
    } catch {
      log.error("Failed to read ClickZonePresets.json: \(error)")
      return []
    }
  }

  private(set) var presets: [ClickZoneLayout]
  private(set) var userLayouts: [ClickZoneLayout] = []
  private(set) var assignments: [ClickZoneAssignment] = []
  private let file: JSONFile<StoredFile>

  init(fileURL: URL, presets: [ClickZoneLayout]) {
    file = JSONFile(url: fileURL)
    self.presets = presets
    guard let stored = file.load() else { return }
    userLayouts = stored.layouts
    // An assignment can outlive its layout only if the file was edited by
    // hand or a preset was dropped from the bundle. Of a file's images, which
    // had assignments of their own up to 1.8.0, the first decides.
    let known = Set(allLayouts.map(\.id))
    for assignment in stored.assignments where known.contains(assignment.layoutID)
      && !assignments.contains(where: { GameFile.sameName($0.file, assignment.file) }) {
      assignments.append(assignment)
    }
  }

  // MARK: - Lookup

  /// Presets first, then the user's layouts.
  var allLayouts: [ClickZoneLayout] { presets + userLayouts }

  func layout(id: UUID) -> ClickZoneLayout? {
    allLayouts.first { $0.id == id }
  }

  func isPreset(_ id: UUID) -> Bool {
    presets.contains { $0.id == id }
  }

  /// A layout's name as shown: presets are named by a localization key.
  func displayName(of layout: ClickZoneLayout) -> String {
    isPreset(layout.id)
      ? Bundle.main.localizedString(forKey: layout.name, value: layout.name, table: nil)
      : layout.name
  }

  func assignments(to layoutID: UUID) -> [ClickZoneAssignment] {
    assignments.filter { $0.layoutID == layoutID }
  }

  /// The layout `game` uses.
  func layout(for game: GameFile) -> ClickZoneLayout? {
    game.names.lazy.compactMap { name in
      self.assignments.first { GameFile.sameName($0.file, name) }
    }.first.flatMap { layout(id: $0.layoutID) }
  }

  // MARK: - Assignments

  /// Make `game` use `layoutID`, replacing any layout it used.
  func assign(_ game: GameFile, to layoutID: UUID) {
    guard layout(id: layoutID) != nil else { return }
    assignments.removeAll { game.matches($0.file) }
    assignments.append(ClickZoneAssignment(file: game.name, layoutID: layoutID))
    save()
  }

  /// Make `game` use `layoutID` if it has no layout yet, or uses `replacing`.
  /// Otherwise it keeps its layout: a new one must not take over a game that
  /// already has one.
  func assignAvailable(_ game: GameFile, to layoutID: UUID, replacing: UUID? = nil) {
    let current = layout(for: game)?.id
    if current == nil || current == replacing { assign(game, to: layoutID) }
  }

  func unassign(_ game: GameFile) {
    assignments.removeAll { game.matches($0.file) }
    save()
  }

  // MARK: - Layouts

  /// Add an empty user layout.
  @discardableResult
  func create(name: String) -> ClickZoneLayout {
    let layout = ClickZoneLayout(name: uniqueName(name),
                                 mouseBindings: ClickZoneLayout.defaultMouseBindings)
    userLayouts.append(layout)
    save()
    return layout
  }

  /// Copy any layout, preset or not, into a new user layout named `name`.
  @discardableResult
  func duplicate(_ id: UUID, name: String) -> ClickZoneLayout? {
    guard let source = layout(id: id) else { return nil }
    let copy = ClickZoneLayout(name: uniqueName(name), zones: source.zones,
                               mouseBindings: source.mouseBindings)
    userLayouts.append(copy)
    save()
    return copy
  }

  /// Replace a user layout. Presets are read-only and ignored.
  func update(_ layout: ClickZoneLayout) {
    guard let i = userLayouts.firstIndex(where: { $0.id == layout.id }) else { return }
    userLayouts[i] = layout
    save()
  }

  /// Remove a user layout and every assignment to it. Presets are ignored.
  func delete(_ id: UUID) {
    guard userLayouts.contains(where: { $0.id == id }) else { return }
    userLayouts.removeAll { $0.id == id }
    assignments.removeAll { $0.layoutID == id }
    save()
  }

  // MARK: - Import / export

  /// A layout as a `.b88zones` file.
  func exportData(for id: UUID) throws -> Data {
    guard let layout = layout(id: id) else { throw CocoaError(.fileNoSuchFile) }
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    return try encoder.encode(ClickZoneLayoutFile(
      name: displayName(of: layout), zones: layout.zones, mouseBindings: layout.mouseBindings))
  }

  /// Add the layout in a `.b88zones` file as a new user layout.
  @discardableResult
  func importLayout(from data: Data) throws -> ClickZoneLayout {
    let file = try JSONDecoder().decode(ClickZoneLayoutFile.self, from: data)
    let layout = ClickZoneLayout(name: uniqueName(file.name), zones: file.zones,
                                 mouseBindings: file.mouseBindings)
    userLayouts.append(layout)
    save()
    return layout
  }

  /// `name`, or `name 2`, `name 3`… when a layout already has it.
  func uniqueName(_ name: String) -> String {
    let taken = Set(allLayouts.map { displayName(of: $0) })
    guard taken.contains(name) else { return name }
    var n = 2
    while taken.contains("\(name) \(n)") { n += 1 }
    return "\(name) \(n)"
  }

  // MARK: - Persistence

  private struct StoredFile: Codable {
    var layouts: [ClickZoneLayout]
    var assignments: [ClickZoneAssignment]
  }

  private func save() {
    file.save(StoredFile(layouts: userLayouts, assignments: assignments))
  }
}
