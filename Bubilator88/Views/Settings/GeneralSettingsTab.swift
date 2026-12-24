import SwiftUI

struct GeneralSettingsTab: View {
  @Bindable var viewModel: EmulatorViewModel

  @Environment(Settings.self) private var settings

  var body: some View {
    // `@Environment` hands back the object, not bindings; this is the
    // Observation-era way to get `$settings` back inside the body.
    @Bindable var settings = settings
    Form {
      Section("Startup") {
        Toggle(isOn: $settings.resumeOnLaunch) {
          Text("Resume where you left off")
          Text("When on, the next launch continues where you left off.")
        }

        Toggle("Check for updates at launch", isOn: $settings.automaticUpdateCheck)
      }

      Section("Behavior") {
        Toggle(isOn: $settings.coldBootOnDrop) {
          Text("Power cycle when a disk is dropped")
          Text("When on, a disk or CD dropped on the screen boots from a cold start.")
        }

        Toggle("Keep running in the background", isOn: $settings.runInBackground)
        Toggle("Play sound in the background", isOn: $settings.backgroundAudio)
          .disabled(!settings.runInBackground)
      }
      .onChange(of: settings.runInBackground) { viewModel.applyBackgroundPolicy() }
      .onChange(of: settings.backgroundAudio) { viewModel.applyBackgroundPolicy() }

      Section {
        Toggle("Show Develop Menu", isOn: $viewModel.showDebugMenu)
      }
    }
    .formStyle(.grouped)
  }
}
