import AppKit
import SwiftUI

/// The control-zone editor: the layout's name and the disks that use it across
/// the top, then the zone list beside the selected zone's label, position,
/// size and key sequence. Zones can also be drawn and moved directly on the
/// emulator screen (`ClickZoneOverlayView`).
///
/// A sheet on the Settings window, presented while an editing session is
/// open: Settings stays blocked, so nothing there (mouse input, deleting the
/// layout) can pull the session out from under the editor, while the main
/// window stays usable for drawing. Dismissing the sheet ends the session.
struct ClickZoneEditorView: View {
  @Bindable var viewModel: EmulatorViewModel
  @Environment(\.dismiss) private var dismiss

  @State private var recorder = ClickZoneKeyRecorder()
  @State private var keyMonitor: Any?
  /// Rows selected in the step list, by index.
  @State private var selectedSteps: Set<Int> = []
  @State private var showsGames = false
  @State private var showsMouseButtons = false
  /// The mouse input whose keys are being recorded, while the popover records.
  @State private var recordingButton: ClickZoneMouseButton?
  @State private var isDetecting = false
  /// What the last zone detection found, shown briefly beside its button.
  @State private var detectionMessage: String?

  private var store: ClickZoneStore { ClickZoneStore.shared }
  private var layout: ClickZoneLayout? { viewModel.clickZoneEditingLayout }

  private var selectedZone: ClickZone? {
    layout?.zones.first { $0.id == viewModel.selectedClickZoneID }
  }

  var body: some View {
    // The zone list and the selected zone's details sit side by side, so the
    // details stay in view however many zones the layout has.
    VStack(spacing: 0) {
      if let layout {
        header(layout)
        Divider()
        HSplitView {
          zoneList(layout)
            .frame(minWidth: 200, idealWidth: 240, maxWidth: 360)
          detail
            .frame(minWidth: 420, maxWidth: .infinity)
        }
        Divider()
        HStack {
          Text("Drag on the emulator screen to add a zone. Drag a zone to move it, or the handles of the selected zone to resize it.")
            .settingsDescriptionStyle()
            .frame(maxWidth: .infinity, alignment: .leading)
          Button("Done") { dismiss() }
            .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
      }
    }
    .frame(minWidth: 640, idealWidth: 720, minHeight: 420, idealHeight: 520)
    .onDisappear {
      stopRecording()
      viewModel.endClickZoneEditing()
    }
    .onChange(of: viewModel.selectedClickZoneID) {
      stopRecording()
      selectedSteps.removeAll()
    }
  }

  // MARK: - Header

  /// The layout's name and the games that use it: set once and rarely
  /// touched, so they share one row and the games open in a popover.
  private func header(_ layout: ClickZoneLayout) -> some View {
    HStack {
      TextField("Name", text: Binding(
        get: { layout.name },
        set: { newValue in viewModel.editClickZones { $0.name = newValue } }
      ))
      .textFieldStyle(.roundedBorder)
      .frame(maxWidth: 280)
      Spacer()
      Button {
        showsMouseButtons.toggle()
      } label: {
        Label("Mouse Buttons", systemImage: "computermouse")
      }
      .help("Keys for the right button, wheel and other buttons")
      .popover(isPresented: $showsMouseButtons, arrowEdge: .bottom) {
        mouseButtonsPopover(layout)
      }
      Button {
        showsGames.toggle()
      } label: {
        Label {
          Text("\(store.assignments(to: layout.id).count) Game(s)")
        } icon: {
          FloppyDiskIcon()
        }
      }
      .help("Games Using This Layout")
      .popover(isPresented: $showsGames, arrowEdge: .bottom) {
        gamesPopover(layout)
      }
    }
    .padding(.horizontal, 12)
    .padding(.vertical, 8)
  }

  // MARK: - Mouse buttons

  /// The key typed by the right and extra buttons and the wheel, anywhere on
  /// the screen. Each row records one key.
  private func mouseButtonsPopover(_ layout: ClickZoneLayout) -> some View {
    VStack(alignment: .leading, spacing: 8) {
      Text("Mouse Buttons")
        .font(.headline)
      Text("One key typed by a mouse input anywhere on the screen. The middle button stays turbo.")
        .settingsDescriptionStyle()
      ForEach(ClickZoneMouseButton.allCases) { button in
        let steps = layout.steps(for: button)
        let recording = recordingButton == button
        HStack {
          Text(button.title)
            .frame(width: 100, alignment: .leading)
          Text(recording ? String(localized: "Press a key…")
            : steps.isEmpty ? "—" : steps.map(\.displayName).joined(separator: " "))
            .font(.body.monospaced())
            .foregroundStyle(steps.isEmpty && !recording ? .secondary : .primary)
            .lineLimit(1)
            .truncationMode(.tail)
          Spacer()
          Button {
            recording ? stopRecording() : startRecording(button: button)
          } label: {
            Image(systemName: recording ? "stop.circle" : "record.circle")
              .iconButtonHitArea()
          }
          .buttonStyle(.borderless)
          .help(recording ? "Stop Recording" : "Record")
          Button {
            viewModel.editClickZones { $0.setSteps([], for: button) }
          } label: {
            Image(systemName: "xmark.circle")
              .iconButtonHitArea()
          }
          .buttonStyle(.borderless)
          .disabled(steps.isEmpty)
          .help("Clear Keys")
        }
      }
    }
    .padding()
    .frame(width: 420)
    .onDisappear { stopRecording() }
  }

  // MARK: - Games

  /// Which games use this layout: the running one, and the others already
  /// assigned.
  private func gamesPopover(_ layout: ClickZoneLayout) -> some View {
    let running = viewModel.game
    let others = store.assignments(to: layout.id).map(\.file)
      .filter { running?.matches($0) != true }
      .map { GameFile(name: $0) }
    return VStack(alignment: .leading, spacing: 8) {
      Text("Games Using This Layout")
        .font(.headline)
      if running == nil {
        Text("Start a game to assign this layout to it.")
          .settingsDescriptionStyle()
      }
      let games = [running].compactMap { $0 } + others
      if !games.isEmpty {
        List(games, id: \.name) { game in
          gameRow(game, layout: layout)
        }
        .listStyle(.bordered)
        .frame(minHeight: 120, idealHeight: 200)
      }
    }
    .toggleStyle(.checkbox)
    .padding()
    .frame(width: 380)
  }

  /// On when `game` uses `layout`. Turning it on moves the game to `layout`
  /// from whatever layout it used.
  private func gameRow(_ game: GameFile, layout: ClickZoneLayout) -> some View {
    let current = store.layout(for: game)
    return Toggle(isOn: Binding(
      get: { current?.id == layout.id },
      set: { on in on ? store.assign(game, to: layout.id) : store.unassign(game) }
    )) {
      Text(verbatim: game.name)
        .lineLimit(1)
        .truncationMode(.middle)
      if let current, current.id != layout.id {
        Text("Uses “\(store.displayName(of: current))”")
      }
    }
  }

  // MARK: - Zones

  /// Every zone of the layout, scrolling on its own. List order is drawing
  /// order: a later zone lies on top and takes the click where zones overlap.
  private func zoneList(_ layout: ClickZoneLayout) -> some View {
    VStack(spacing: 0) {
      ScrollViewReader { proxy in
        List(selection: $viewModel.selectedClickZoneID) {
          Section("Zones") {
            ForEach(Array(layout.zones.enumerated()), id: \.element.id) { index, zone in
              zoneRow(zone, index: index)
                .tag(zone.id)
                .contextMenu {
                  Button("Delete Zone", role: .destructive) {
                    viewModel.selectedClickZoneID = zone.id
                    viewModel.deleteSelectedClickZone()
                  }
                }
            }
            .onMove { from, to in
              viewModel.editClickZones { $0.zones.move(fromOffsets: from, toOffset: to) }
            }
          }
        }
        .onDeleteCommand { viewModel.deleteSelectedClickZone() }
        .focusListOnChange(of: viewModel.selectedClickZoneID)
        .overlay {
          if layout.zones.isEmpty {
            Text("No zones yet.")
              .settingsDescriptionStyle()
          }
        }
        // A zone picked on the emulator screen may be scrolled out of view.
        .onChange(of: viewModel.selectedClickZoneID) { _, id in
          if let id { withAnimation { proxy.scrollTo(id) } }
        }
      }
      Divider()
      HStack {
        Button {
          viewModel.deleteSelectedClickZone()
        } label: {
          Image(systemName: "minus")
            .iconButtonHitArea()
        }
        .buttonStyle(.borderless)
        .disabled(viewModel.selectedClickZoneID == nil)
        .help("Delete Zone")
        Divider()
          .frame(height: 16)
        if isDetecting {
          ProgressView()
            .controlSize(.small)
        } else {
          Button {
            detectZones()
          } label: {
            Image(systemName: "text.viewfinder")
              .iconButtonHitArea()
          }
          .buttonStyle(.borderless)
          .help("Detect Zones from Screen Text")
        }
        if let detectionMessage {
          Text(detectionMessage)
            .settingsDescriptionStyle()
            .lineLimit(1)
            .truncationMode(.tail)
        }
        Spacer()
      }
      .padding(6)
      // The result is news only for a moment.
      .task(id: detectionMessage) {
        guard detectionMessage != nil else { return }
        try? await Task.sleep(for: .seconds(4))
        detectionMessage = nil
      }
    }
  }

  /// Read the paused screen's text and add a zone for each line.
  private func detectZones() {
    isDetecting = true
    detectionMessage = nil
    Task {
      let added = await viewModel.detectClickZones()
      isDetecting = false
      detectionMessage = added > 0
        ? String(localized: "Added \(added) zone(s).")
        : String(localized: "No new text found.")
    }
  }

  private func zoneRow(_ zone: ClickZone, index: Int) -> some View {
    HStack {
      Text(zone.label.isEmpty ? String(localized: "Zone \(index + 1)") : zone.label)
        .lineLimit(1)
      Spacer()
      Text(zone.steps.map(\.displayName).joined(separator: " "))
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .truncationMode(.tail)
    }
  }

  /// The selected zone's rectangle and keys, or a hint when none is selected.
  @ViewBuilder
  private var detail: some View {
    if let zone = selectedZone {
      Form {
        zoneSection(zone)
        keysSection(zone)
      }
      .formStyle(.grouped)
    } else {
      Text("Select a zone in the list or on the emulator screen.")
        .settingsDescriptionStyle()
        .multilineTextAlignment(.center)
        .padding()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
  }

  private func zoneSection(_ zone: ClickZone) -> some View {
    Section("Selected Zone") {
      TextField("Label", text: Binding(
        get: { zone.label },
        set: { newValue in viewModel.editClickZone(id: zone.id) { $0.label = newValue } }
      ))
      LabeledContent("Position") {
        HStack {
          numberField("X", zone: zone, \.x)
          numberField("Y", zone: zone, \.y)
        }
      }
      LabeledContent("Size") {
        HStack {
          numberField("Width", zone: zone, \.width)
          numberField("Height", zone: zone, \.height)
        }
      }
      Text("In screen pixels (640 × 400).")
        .settingsDescriptionStyle()
    }
  }

  /// A pixel field for one side of the zone's rectangle. The typed value is
  /// clamped on commit so the zone stays on screen and at least the minimum
  /// size.
  private func numberField(_ title: LocalizedStringKey, zone: ClickZone,
                           _ field: WritableKeyPath<ClickZoneRect, Int>) -> some View {
    ClickZoneNumberField(
      title: title,
      value: zone.rect[keyPath: field],
      commit: { newValue in
        var rect = zone.rect
        rect[keyPath: field] = newValue
        let clamped = rect.clamped()
        viewModel.editClickZone(id: zone.id) { $0.rect = clamped }
        return clamped[keyPath: field]
      })
  }

  // MARK: - Keys

  private func keysSection(_ zone: ClickZone) -> some View {
    Section("Keys") {
      Text("Pressed in order when the zone is clicked or the controller's confirm button is pressed.")
        .settingsDescriptionStyle()
      if zone.steps.isEmpty {
        Text("No keys yet. Press Record, then type the keys.")
          .settingsDescriptionStyle()
      } else {
        // A List rather than rows of the Form: only a List gives native drag
        // reordering and row selection for Delete.
        List(selection: $selectedSteps) {
          ForEach(Array(zone.steps.enumerated()), id: \.offset) { index, step in
            stepRow(step: step)
              .tag(index)
          }
          .onMove { from, to in
            viewModel.editClickZone(id: zone.id) { $0.steps.move(fromOffsets: from, toOffset: to) }
            selectedSteps.removeAll()
          }
        }
        .listStyle(.bordered)
        .alternatingRowBackgrounds()
        .sizedToContentList()
        .focusListOnChange(of: selectedSteps)
        .onDeleteCommand { removeSelectedSteps(from: zone) }
      }
      if viewModel.isRecordingClickZoneKeys {
        Text("Recording: keys pressed together become one step.")
          .settingsDescriptionStyle()
      }
      HStack {
        Button {
          viewModel.isRecordingClickZoneKeys ? stopRecording() : startRecording(into: zone.id)
        } label: {
          Label(viewModel.isRecordingClickZoneKeys ? "Stop Recording" : "Record",
                systemImage: viewModel.isRecordingClickZoneKeys ? "stop.circle" : "record.circle")
        }
        Spacer()
        Button("Remove Step") {
          removeSelectedSteps(from: zone)
        }
        .disabled(selectedSteps.isEmpty)
        Button("Clear Keys") {
          viewModel.editClickZone(id: zone.id) { $0.steps.removeAll() }
          selectedSteps.removeAll()
        }
        .disabled(zone.steps.isEmpty)
      }
    }
  }

  private func stepRow(step: ClickZoneStep) -> some View {
    Text(step.displayName)
      .font(.body.monospaced())
      .lineLimit(1)
      .truncationMode(.middle)
  }

  private func removeSelectedSteps(from zone: ClickZone) {
    let offsets = IndexSet(selectedSteps)
    guard !offsets.isEmpty else { return }
    viewModel.editClickZone(id: zone.id) { $0.steps.remove(atOffsets: offsets) }
    selectedSteps.removeAll()
  }

  // MARK: - Recording

  /// Capture key presses app-wide and turn them into steps of zone `id`.
  /// Events are consumed so they neither type into this window nor reach the
  /// emulator; ⌘ shortcuts still pass through.
  private func startRecording(into id: UUID) {
    record { step in
      viewModel.editClickZone(id: id) { $0.steps.append(step) }
    }
  }

  /// Record the key of a mouse input, replacing what it typed.
  private func startRecording(button: ClickZoneMouseButton) {
    record { step in
      // One key per input: the first key pressed, then recording ends.
      guard let key = step.keys.first else { return }
      viewModel.editClickZones { $0.setSteps([ClickZoneStep(keys: [key])], for: button) }
      stopRecording()
    }
    recordingButton = button
  }

  private func record(_ onStep: @escaping (ClickZoneStep) -> Void) {
    stopRecording()
    recorder = ClickZoneKeyRecorder()
    viewModel.isRecordingClickZoneKeys = true
    keyMonitor = NSEvent.addLocalMonitorForEvents(
      matching: [.keyDown, .keyUp, .flagsChanged]
    ) { event in
      if event.type != .flagsChanged && event.modifierFlags.contains(.command) { return event }
      guard let (keyCode, down) = Self.keyTransition(event),
            let key = KeyMapping.pc88Key(for: keyCode) else { return nil }
      let step = down ? recorder.keyDown(key) : recorder.keyUp(key)
      if let step { onStep(step) }
      return nil
    }
  }

  private func stopRecording() {
    if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
    keyMonitor = nil
    recordingButton = nil
    viewModel.isRecordingClickZoneKeys = false
  }

  /// The Mac key code and direction of a key event. Modifier keys arrive as
  /// `flagsChanged`; right-hand variants fold into the left-hand codes
  /// `KeyMapping` knows, as `KeyEventView` does.
  private static func keyTransition(_ event: NSEvent) -> (UInt16, Bool)? {
    switch event.type {
    case .keyDown:
      return event.isARepeat ? nil : (event.keyCode, true)
    case .keyUp:
      return (event.keyCode, false)
    case .flagsChanged:
      let modifiers: [UInt16: (UInt16, NSEvent.ModifierFlags)] = [
        0x38: (0x38, .shift), 0x3C: (0x38, .shift),
        0x3B: (0x3B, .control), 0x3E: (0x3B, .control),
        0x3A: (0x3A, .option), 0x3D: (0x3A, .option),
        0x39: (0x39, .capsLock),
      ]
      guard let (code, flag) = modifiers[event.keyCode] else { return nil }
      return (code, event.modifierFlags.contains(flag))
    default:
      return nil
    }
  }
}

extension ClickZoneMouseButton {
  var title: LocalizedStringKey {
    switch self {
    case .right: "Right Button"
    case .button4: "Button 4"
    case .button5: "Button 5"
    case .wheelUp: "Wheel Up"
    case .wheelDown: "Wheel Down"
    }
  }
}

extension View {
  /// A fixed, fully clickable area for the icon of a borderless button, whose
  /// hit area is otherwise just the glyph's own pixels.
  func iconButtonHitArea() -> some View {
    frame(width: 24, height: 20)
      .contentShape(Rectangle())
  }
}

/// The floppy icon the status bar shows for the drives.
struct FloppyDiskIcon: View {
  var body: some View {
    Image("FloppyDisk")
      .renderingMode(.template)
      .resizable()
      .frame(width: 12, height: 12)
  }
}

/// An integer field that keeps what is being typed as text and commits on
/// Return or when focus leaves. Committing per keystroke would clamp "3" up
/// to the minimum before the second digit of "30" could be typed.
private struct ClickZoneNumberField: View {
  let title: LocalizedStringKey
  let value: Int
  /// Applies the typed number and returns the value the model kept.
  let commit: (Int) -> Int

  @State private var text = ""
  @FocusState private var focused: Bool

  var body: some View {
    TextField(title, text: $text)
      .focused($focused)
      .labelsHidden()
      .multilineTextAlignment(.trailing)
      .frame(width: 64)
      .help(Text(title))
      .onAppear { text = String(value) }
      .onChange(of: value) { text = String(value) }
      .onSubmit(finish)
      .onChange(of: focused) { if !focused { finish() } }
  }

  private func finish() {
    if let number = Int(text.trimmingCharacters(in: .whitespaces)) {
      text = String(commit(number))
    } else {
      text = String(value)
    }
  }
}
