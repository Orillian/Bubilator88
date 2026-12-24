import SwiftUI

/// macOS Settings window: a sidebar of panes, as in System Settings. Each pane
/// lives in its own file beside this one.
struct SettingsView: View {
  let viewModel: EmulatorViewModel

  @AppStorage("settingsPane") private var selection: SettingsPane = .general
  @State private var columnVisibility: NavigationSplitViewVisibility = .all
  /// Kept here because switching panes discards the pane's own state.
  @State private var registrationDraft = AutomationRegistrationDraft()

  var body: some View {
    // A split view rather than a `.sidebarAdaptable` TabView: in a settings
    // window that one keeps its sidebar toggle whatever the toolbar says.
    NavigationSplitView(columnVisibility: $columnVisibility) {
      List(selection: $selection) {
        rows([.general, .save, .integrations])
        Section("PC-8801") { rows([.machine]) }
        Section("Output") { rows([.display, .audio]) }
        Section("Input") { rows([.keyboard, .mouse, .controller]) }
      }
      .toolbar(removing: .sidebarToggle)
      .frame(minWidth: 200)
      .navigationSplitViewColumnWidth(200)
    } detail: {
      detail
        .navigationTitle(selection.title)
        // An empty toolbar collapses to a plain title bar with a small title.
        .toolbar { ToolbarSpacer(.flexible) }
    }
    // One size for every pane, so switching never resizes the window; long
    // panes scroll.
    .frame(width: 720, height: 560)
    .background(UnifiedToolbarStyle())
    // Dragging the divider can still close the sidebar, and with no toggle
    // button nothing would show how to bring it back.
    .onChange(of: columnVisibility) { columnVisibility = .all }
  }

  private func rows(_ panes: [SettingsPane]) -> some View {
    ForEach(panes, id: \.self) { pane in
      Label {
        Text(pane.title)
      } icon: {
        SettingsPaneIcon(systemImage: pane.systemImage, color: pane.color)
      }
    }
  }

  @ViewBuilder private var detail: some View {
    switch selection {
    case .general: GeneralSettingsTab(viewModel: viewModel)
    case .save: SaveSettingsTab()
    case .integrations: IntegrationsSettingsTab(viewModel: viewModel, registrationDraft: $registrationDraft)
    case .machine: MachineSettingsTab()
    case .display: DisplaySettingsTab(viewModel: viewModel)
    case .audio: AudioSettingsTab(viewModel: viewModel)
    case .keyboard: KeyboardSettingsTab()
    case .mouse: MouseSettingsTab(viewModel: viewModel)
    case .controller: ControllerSettingsTab(viewModel: viewModel)
    }
  }
}

/// The colored tile System Settings draws behind each sidebar symbol.
private struct SettingsPaneIcon: View {
  let systemImage: String
  let color: Color

  var body: some View {
    Image(systemName: systemImage)
      .font(.system(size: 11, weight: .medium))
      .foregroundStyle(.white)
      .frame(width: 20, height: 20)
      .background(color.gradient, in: .rect(cornerRadius: 5))
  }
}

/// Gives the settings window System Settings' toolbar. A settings scene forces
/// the tall, centered preference-tab style and ignores `.windowToolbarStyle`.
private struct UnifiedToolbarStyle: NSViewRepresentable {
  final class Probe: NSView {
    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      window?.toolbarStyle = .unified
    }
  }

  func makeNSView(context: Context) -> Probe { Probe() }
  func updateNSView(_ view: Probe, context: Context) {}
}

private enum SettingsPane: String {
  case general, save, integrations, machine, display, audio, keyboard, mouse, controller

  var title: LocalizedStringKey {
    switch self {
    case .general: "General"
    case .save: "Save"
    case .integrations: "Integrations"
    case .machine: "Machine"
    case .display: "Display"
    case .audio: "Audio"
    case .keyboard: "Keyboard"
    case .mouse: "Mouse"
    case .controller: "Controller"
    }
  }

  var color: Color {
    switch self {
    case .general, .keyboard, .mouse, .controller: .gray
    case .save, .display: .blue
    case .integrations: .purple
    case .machine: .orange
    case .audio: .pink
    }
  }

  var systemImage: String {
    switch self {
    case .general: "gear"
    case .save: "folder"
    case .integrations: "puzzlepiece.extension"
    case .machine: "cpu"
    case .display: "display"
    case .audio: "speaker.wave.2"
    case .keyboard: "keyboard"
    case .mouse: "computermouse"
    case .controller: "gamecontroller"
    }
  }
}
