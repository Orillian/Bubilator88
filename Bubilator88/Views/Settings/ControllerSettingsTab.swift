import Bubilator88Core
import SwiftUI

struct ControllerSettingsTab: View {
  let viewModel: EmulatorViewModel
  @Environment(Settings.self) private var settings
  @State private var listeningButton: ControllerButton?
  @State private var keyMonitor: Any?
  /// Whether the mapping section edits the running game's buttons rather than
  /// the shared ones. Without a game it is the shared ones either way.
  @State private var editsGame = false

  var body: some View {
    // `@Environment` hands back the object, not bindings; this is the
    // Observation-era way to get `$settings` back inside the body.
    @Bindable var settings = settings
    let gc = viewModel.gameController

    Form {
      Section {
        Toggle("Enable Game Controller", isOn: $settings.gameControllerEnabled)
          .onChange(of: settings.gameControllerEnabled) { _, newValue in
            if newValue {
              gc.start(viewModel: viewModel)
            } else {
              gc.stop()
            }
          }

        if gc.connectedControllers.isEmpty {
          Text("No controller connected.")
            .settingsDescriptionStyle()
        } else if gc.connectedControllers.count == 1 {
          Text("Connected: \(gc.connectedControllers[0].displayName)")
            .settingsDescriptionStyle()
        } else {
          Picker("Active Controller", selection: Binding(
            get: { gc.activeControllerInfo?.id },
            set: { id in if let id { gc.selectController(id: id) } }
          )) {
            ForEach(gc.connectedControllers) { c in
              Text(c.displayName).tag(Optional(c.id))
            }
          }
          .pickerStyle(.menu)
        }

        Toggle(isOn: $settings.controllerHapticEnabled) {
          Text("Enable Haptic Feedback")
          Text("Vibrates the controller when SSG noise effects (explosions, impacts) are detected.")
        }
        .disabled(!settings.gameControllerEnabled)
      }

      Section("Control Zones") {
        Toggle("Use for Control Zones", isOn: $settings.clickZoneUsesController)
          .disabled(!settings.gameControllerEnabled)
        Picker("Confirm Button", selection: $settings.clickZoneConfirmButton) {
          ForEach(ControllerButton.allCases.filter { !Self.directionButtons.contains($0) }) { button in
            Text(button.displayName).tag(button.rawValue)
          }
        }
        .disabled(!settings.gameControllerEnabled || !settings.clickZoneUsesController)
        Text("The D-pad and left stick move between the control zones on the screen, and the confirm button plays the zone's keys. These buttons cannot be mapped to keys, as long as the mounted disk has control zones.")
          .settingsDescriptionStyle()
      }

      if let active = gc.activeControllerInfo, settings.gameControllerEnabled {
        let category = active.productCategory
        let game = editsGame ? viewModel.bootDiskFile : nil
        let gameButtons = gc.gameMappings.buttons(for: game)
        let currentMapping = gc.mapping(for: category).overlaid(with: gameButtons)

        Section("Button Mapping — \(active.displayName)") {
          if let diskFile = viewModel.bootDiskFile {
            Picker("Applies To", selection: $editsGame) {
              Text("All Games").tag(false)
              Text(verbatim: diskFile).tag(true)
            }
            .pickerStyle(.menu)
            .onChange(of: editsGame) { cancelListening() }
          }

          ForEach(active.availableButtons) { button in
            let isGameOwn = gameButtons[button.rawValue] != nil
            ButtonMappingRow(
              button: button,
              brand: active.brand,
              mapping: currentMapping,
              isListening: listeningButton == button,
              isReserved: isReservedForControlZones(button),
              onAssign: { startListening(for: button, category: category, game: game) },
              onClear: { assign(.none, to: button, category: category, game: game) },
              onRevert: game.flatMap { game in
                isGameOwn ? {
                  cancelListening()
                  gc.removeGameAction(for: button, diskFile: game)
                } : nil
              }
            )
          }

          if let game {
            Button("Use the Mapping for All Games") {
              cancelListening()
              gc.removeGameMapping(diskFile: game)
            }
            .font(.caption)
            .disabled(gameButtons.isEmpty)
          } else {
            Button("Reset to Defaults") {
              cancelListening()
              gc.setMapping(ControllerButtonMapping(), for: category)
            }
            .font(.caption)
          }
        }
      }
    }
    .formStyle(.grouped)
    // Open on the mapping in use, and follow the game when another one boots.
    .onChange(of: viewModel.bootDiskFile, initial: true) { _, diskFile in
      cancelListening()
      editsGame = !gc.gameMappings.buttons(for: diskFile).isEmpty
    }
    .onDisappear { cancelListening() }
  }

  private static let directionButtons: Set<ControllerButton> = [.dpadUp, .dpadDown, .dpadLeft, .dpadRight]

  /// Buttons that control zones use while they use the controller.
  private func isReservedForControlZones(_ button: ControllerButton) -> Bool {
    guard settings.clickZoneUsesController else { return false }
    return Self.directionButtons.contains(button) || button.rawValue == settings.clickZoneConfirmButton
  }

  /// Map `button` for the game on `game`, or for all games when nil.
  private func assign(_ action: ButtonAction, to button: ControllerButton, category: String, game: String?) {
    cancelListening()
    let gc = viewModel.gameController
    if let game {
      gc.setGameAction(action, for: button, diskFile: game)
    } else {
      var m = gc.mapping(for: category)
      m.buttons[button.rawValue] = action
      gc.setMapping(m, for: category)
    }
  }

  private func startListening(for button: ControllerButton, category: String, game: String?) {
    cancelListening()
    listeningButton = button
    keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
      let display = displayKeyName(for: event)
      let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        .subtracting([.capsLock, .numericPad, .function, .help])
      let shortcut = HostShortcut(
        keyCode: event.keyCode,
        modifierFlagsRaw: flags.rawValue,
        displayKey: display
      )
      assign(.hostShortcut(shortcut), to: button, category: category, game: game)
      return nil
    }
  }

  /// Pick a short human-readable label for a key event (e.g. "S", "tab", "↑", "KP 8").
  private func displayKeyName(for event: NSEvent) -> String {
    if let name = macKeyLegend(for: event.keyCode) { return name }
    if let raw = event.charactersIgnoringModifiers, !raw.isEmpty {
      return raw.uppercased()
    }
    return "key\(event.keyCode)"
  }

  private func cancelListening() {
    if let monitor = keyMonitor {
      NSEvent.removeMonitor(monitor)
      keyMonitor = nil
    }
    listeningButton = nil
  }
}

/// A single row in the button mapping list.
struct ButtonMappingRow: View {
  let button: ControllerButton
  let brand: ControllerButton.Brand
  let mapping: ControllerButtonMapping
  let isListening: Bool
  /// Taken by control zones: shown, but not mappable.
  var isReserved: Bool = false
  let onAssign: () -> Void
  let onClear: () -> Void
  /// Follow the mapping for all games again. Nil when the button already does.
  var onRevert: (() -> Void)?

  var body: some View {
    let action = mapping.action(for: button)
    let labelText = isReserved ? String(localized: "Control Zones") : isListening ? "Press a key..." : label(for: action)

    HStack {
      if let symbol = button.sfSymbolName(for: brand) {
        Image(systemName: symbol)
          .frame(width: 20)
      }
      Text(button.displayName(for: brand))
      Spacer()
      Button {
        onAssign()
      } label: {
        // On the label: a bordered button ignores a style set from outside.
        Text(verbatim: labelText)
          .foregroundStyle(isListening ? .orange : action.isNone || isReserved ? .secondary : .primary)
      }
      .buttonStyle(.bordered)
      .font(.caption)
      .disabled(isReserved)
      if let onRevert, !isReserved {
        Button {
          onRevert()
        } label: {
          Image(systemName: "arrow.uturn.backward")
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help("Use the Mapping for All Games")
      }
      if !action.isNone && !isReserved {
        Button(role: .destructive) {
          onClear()
        } label: {
          Image(systemName: "xmark.circle.fill")
            .foregroundStyle(.red)
            .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help("Clear assignment")
      }
    }
  }

  private func label(for action: ButtonAction) -> String {
    switch action {
    case .none: return "None"
    case .pc88Key(let k):
      return k.isNone ? "None" : PC88KeyChoice.name(for: k)
    case .hostShortcut(let s):
      return s.displayLabel
    }
  }
}
