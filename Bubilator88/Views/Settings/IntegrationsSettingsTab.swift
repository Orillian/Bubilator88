import SwiftUI

struct IntegrationsSettingsTab: View {
  @Bindable var viewModel: EmulatorViewModel
  @Binding var registrationDraft: AutomationRegistrationDraft

  @Environment(Settings.self) private var settings

  var body: some View {
    // `@Environment` hands back the object, not bindings; this is the
    // Observation-era way to get `$settings` back inside the body.
    @Bindable var settings = settings
    Form {
      Section {
        Toggle(isOn: $settings.diskThumbnails) {
          Text("Show disk image thumbnails in Finder")
          Text("When on, Finder briefly boots each disk image to show its screen as the icon.")
        }
      }

      Section {
        Toggle(isOn: $settings.discordPresence) {
          Text("Show the game you're playing in Discord")
          Text("When on, your Discord profile shows the game on screen.")
        }
      }
      .onChange(of: settings.discordPresence) { viewModel.updateDiscordPresence() }

      Section("AI Tool Control (MCP)") {
        Toggle(isOn: $viewModel.automationEnabled) {
          Text("Allow control from AI tools")
          Text("When on, AI tools that support MCP can operate and inspect the emulator.")
        }
        if viewModel.automationEnabled {
          TextField("Port", value: $viewModel.automationPort, format: .number.grouping(.never))
          if !Settings.automationPortRange.contains(viewModel.automationPort) {
            Text("Choose a port from 1024 to 65535.")
              .font(.subheadline)
              .foregroundStyle(.red)
          }
          AutomationRegistrationView(
            viewModel: viewModel, client: $settings.automationClient, draft: $registrationDraft)
        }
      }
    }
    .formStyle(.grouped)
  }
}

/// The registration text as edited, and the generated text it started from.
struct AutomationRegistrationDraft {
  var generated = ""
  var text = ""
}

/// The registration for the chosen AI tool, editable so the user can fix it
/// when the tool's syntax has moved on, and copied as shown.
private struct AutomationRegistrationView: View {
  let viewModel: EmulatorViewModel
  @Binding var client: AutomationClient
  @Binding var draft: AutomationRegistrationDraft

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
      PlainTextEditor(text: $draft.text)
        .frame(height: 96)
      HStack(alignment: .firstTextBaseline) {
        Text(client.instruction)
          .settingsDescriptionStyle()
        Spacer()
        Button("Copy", systemImage: "document.on.clipboard") { viewModel.copyAutomationRegistration(draft.text) }
      }
    }
    // Edits last until the client or the port changes the text underneath.
    .onChange(of: generated, initial: true) {
      guard draft.generated != generated else { return }
      draft = AutomationRegistrationDraft(generated: generated, text: generated)
    }
  }
}
