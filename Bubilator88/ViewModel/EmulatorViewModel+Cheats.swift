import AppKit
import Bubilator88Core
import UniformTypeIdentifiers

// 88PAR cheat codes. A `.pat` file is imported into `CheatStore` for the
// running game (`game`); its set is active, and the enabled groups run once
// per frame, before the frame, from the loop thread. See
// docs/develop/PAR_CHEAT_CODES.md.
extension EmulatorViewModel {

  var activeCheatSet: CheatSet? {
    game.flatMap(CheatStore.shared.set(for:))
  }

  /// From the Disk menu: choose a `.pat` file to import.
  func openCheatFile() {
    let panel = NSOpenPanel()
    panel.allowsMultipleSelection = false
    panel.canChooseDirectories = false
    // Only `.pat`. The extension has no declared type of its own, so this is
    // the dynamic type for it, which matches the extension in any case.
    panel.allowedContentTypes = [UTType(filenameExtension: "pat", conformingTo: .data)].compactMap { $0 }
    panel.message = String(localized: "Choose a cheat file (.pat) for this game",
                           comment: "Prompt in the open panel for importing an 88PAR .pat file")
    panel.directoryURL = OpenPanelFolders.shared.folder(for: .cheat)
    guard panel.runModal() == .OK, let url = panel.url else { return }
    OpenPanelFolders.shared.remember(file: url, for: .cheat)
    importCheatFile(url: url)
  }

  /// Import a `.pat` file for the running game. Its groups start off.
  func importCheatFile(url: URL) {
    guard let game = cheatTarget() else { return }
    let text: String
    do {
      text = PATFile.decodeText(try Data(contentsOf: url))
    } catch {
      showAlert(title: String(localized: "Cannot Import Cheat File"), message: error.localizedDescription)
      return
    }
    guard PATFile.parse(text).contains(where: { !$0.codes.isEmpty }) else {
      showAlert(title: String(localized: "Cannot Import Cheat File"),
                message: String(localized: "The file contains no cheat codes."))
      return
    }
    CheatStore.shared.importSet(name: url.lastPathComponent, text: text, for: game)
    syncActiveCheats()
    showToast(String(localized: "Cheat file imported: \(url.lastPathComponent)"))
  }

  /// Use a bundled preset for the running game. Its groups start off,
  /// so nothing is applied yet and no toast says otherwise: reopening the menu
  /// shows the groups to switch on.
  func useCheatPreset(_ preset: CheatPreset) {
    guard let game = cheatTarget() else { return }
    CheatStore.shared.importSet(name: preset.title, text: preset.text, for: game,
                                preset: preset.title)
    syncActiveCheats()
  }

  /// The running game, or nil after explaining that one must be started first.
  private func cheatTarget() -> GameFile? {
    if game == nil {
      showAlert(title: String(localized: "Cannot Import Cheat File"),
                message: String(localized: "Start the game first. Cheat codes are kept for each game."))
    }
    return game
  }

  func isCheatGroupEnabled(_ index: Int) -> Bool {
    activeCheatSet?.enabledGroups.contains(index) ?? false
  }

  func setCheatGroup(_ index: Int, enabled: Bool) {
    guard let set = activeCheatSet else { return }
    CheatStore.shared.setGroup(index, enabled: enabled, in: set.id)
    syncActiveCheats()
  }

  func disableAllCheats() {
    guard let set = activeCheatSet else { return }
    CheatStore.shared.disableAll(in: set.id)
    syncActiveCheats()
  }

  /// Hand the loop the codes it should run. Main thread only; call it
  /// whenever the game or the store changes.
  func syncActiveCheats() {
    let codes = activeCheatSet.map { CheatStore.shared.enabledCodes(of: $0) } ?? []
    emu.sync { s in s.activeCheatCodes = codes }
  }

  /// Run the enabled groups once. On the emulation thread, between frames.
  nonisolated func applyCheats(_ s: EmulationState) {
    for group in s.activeCheatCodes {
      s.pc88.runPATCodes(group)
    }
  }
}
