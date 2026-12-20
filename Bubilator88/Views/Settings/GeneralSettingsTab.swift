import Bubilator88Core
import SwiftUI

struct GeneralSettingsTab: View {
  @Bindable var viewModel: EmulatorViewModel

  @Environment(Settings.self) private var settings

  var body: some View {
    // `@Environment` hands back the object, not bindings; this is the
    // Observation-era way to get `$settings` back inside the body.
    @Bindable var settings = settings
    Form {
      Section("Hardware Configuration") {
        Picker("Monitor", selection: $settings.monitorType) {
          Text("24 kHz (Dedicated)").tag(MonitorType.khz24)
          Text("15 kHz (Standard)").tag(MonitorType.khz15)
        }
        .pickerStyle(.menu)
        Text("DIP SW1-8 on real hardware. The monitor's horizontal frequency decides the VSYNC rate: 55.4 Hz at 24 kHz, 62.4 Hz at 15 kHz. Applied on next reset.")
          .settingsDescriptionStyle()

        Toggle("Memory wait", isOn: $settings.memoryWaitDip)
        Text("DIP SW1-6 on real hardware. Adds one wait state to main memory and text VRAM accesses, slowing the machine slightly. Off on a factory-default PC-8801. Applied on next reset.")
          .settingsDescriptionStyle()

        Picker("Extended RAM", selection: $settings.extramCards) {
          Text("None").tag(0)
          Text("128 KB").tag(1)
          Text("1 MB").tag(8)
        }
        .pickerStyle(.menu)
        Text("Applied on next reset.")
          .settingsDescriptionStyle()

        Toggle("PCG-8800", isOn: $settings.pcgEnabled)
        Text("Programmable character generator with three-voice sound. Turn it off for software that misbehaves with it, or to see a game without its PCG characters. Applied on next reset.")
          .settingsDescriptionStyle()
      }

      Section("AI Upscale Models") {
        ForEach(AIModelStore.downloadableModels, id: \.name) { model in
          downloadableModelRow(model)
        }
        Text("Downloaded the first time its filter is selected.")
          .settingsDescriptionStyle()
      }

      Section {
        Toggle("Resume where you left off", isOn: $settings.resumeOnLaunch)
        Text("When on, the next launch continues where you left off.")
          .settingsDescriptionStyle()
      }

      Section {
        Toggle("Power cycle when a disk is dropped", isOn: $settings.coldBootOnDrop)
        Text("When on, a disk or CD dropped on the screen boots from a cold start.")
          .settingsDescriptionStyle()
      }

      Section {
        Toggle("Keep running in the background", isOn: $settings.runInBackground)
        Toggle("Play sound in the background", isOn: $settings.backgroundAudio)
          .disabled(!settings.runInBackground)
      }
      .onChange(of: settings.runInBackground) { viewModel.applyBackgroundPolicy() }
      .onChange(of: settings.backgroundAudio) { viewModel.applyBackgroundPolicy() }

      Section {
        Toggle("Show disk image thumbnails in Finder", isOn: $settings.diskThumbnails)
        Text("When on, Finder briefly boots each disk image to show its screen as the icon.")
          .settingsDescriptionStyle()
      }

      Section {
        Toggle("Show the game you're playing in Discord", isOn: $settings.discordPresence)
        Text("When on, your Discord profile shows the game on screen.")
          .settingsDescriptionStyle()
      }
      .onChange(of: settings.discordPresence) { viewModel.updateDiscordPresence() }

      Section("AI Tool Control (MCP)") {
        Toggle("Allow control from AI tools", isOn: $viewModel.automationEnabled)
        Text("When on, AI tools that support MCP can operate and inspect the emulator.")
          .settingsDescriptionStyle()
        if viewModel.automationEnabled {
          TextField("Port", value: $viewModel.automationPort, format: .number.grouping(.never))
          if !Settings.automationPortRange.contains(viewModel.automationPort) {
            Text("Choose a port from 1024 to 65535.")
              .font(.subheadline)
              .foregroundStyle(.red)
          }
          AutomationRegistrationView(viewModel: viewModel, client: $settings.automationClient)
        }
      }

      Section {
        Toggle("Check for updates at launch", isOn: $settings.automaticUpdateCheck)
      }

      Section {
        Toggle("Show Develop Menu", isOn: $viewModel.showDebugMenu)
      }
    }
    .formStyle(.grouped)
  }

  /// One row per downloadable model: which filter it serves, whether it is on
  /// this Mac, and a Delete button once it is.
  private func downloadableModelRow(_ model: DownloadableAIModel) -> some View {
    let filterName = EmulatorViewModel.VideoFilter.allCases
      .first { $0.downloadableModel == model }?.rawValue ?? model.name
    let installed = viewModel.isAIModelInstalled(model)
    let size = ByteCountFormatter.string(fromByteCount: model.byteCount, countStyle: .file)
    return HStack {
      VStack(alignment: .leading, spacing: 2) {
        Text(filterName)
        Text(installed ? "Downloaded" : "Not downloaded (\(size))")
          .settingsDescriptionStyle()
      }
      Spacer()
      if installed {
        Button("Delete", role: .destructive) { viewModel.deleteAIModel(model) }
          .disabled(viewModel.aiModelDownload != nil)
      }
    }
  }
}

/// The registration for the chosen AI tool, editable so the user can fix it
/// when the tool's syntax has moved on, and copied as shown.
private struct AutomationRegistrationView: View {
  let viewModel: EmulatorViewModel
  @Binding var client: AutomationClient
  @State private var text = ""

  private var generated: String {
    client.registration(url: viewModel.automationServerURL, token: Settings.shared.automationToken)
  }

  var body: some View {
    Picker("Register With", selection: $client) {
      Section("Terminal") {
        ForEach(AutomationClient.terminal) { Text($0.name).tag($0) }
      }
      Section("Editors") {
        ForEach(AutomationClient.editors) { Text($0.name).tag($0) }
      }
      Divider()
      Text(AutomationClient.other.name).tag(AutomationClient.other)
    }
    VStack(alignment: .leading, spacing: 6) {
      PlainTextEditor(text: $text)
        .frame(height: 96)
      HStack(alignment: .firstTextBaseline) {
        Text(client.instruction)
          .settingsDescriptionStyle()
        Spacer()
        Button("Copy", systemImage: "document.on.clipboard") { viewModel.copyAutomationRegistration(text) }
      }
    }
    // Edits last until the client or the port changes the text underneath.
    .onChange(of: generated, initial: true) { text = generated }
  }
}
