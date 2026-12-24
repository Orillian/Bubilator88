import Bubilator88Core
import SwiftUI

struct MachineSettingsTab: View {
  @Environment(Settings.self) private var settings

  var body: some View {
    // `@Environment` hands back the object, not bindings; this is the
    // Observation-era way to get `$settings` back inside the body.
    @Bindable var settings = settings
    Form {
      Section {
        Picker(selection: $settings.monitorType) {
          Text("24 kHz (Dedicated)").tag(MonitorType.khz24)
          Text("15 kHz (Standard)").tag(MonitorType.khz15)
        } label: {
          Text("Monitor")
          Text("DIP SW1-8 on real hardware. The monitor's horizontal frequency decides the VSYNC rate: 55.4 Hz at 24 kHz, 62.4 Hz at 15 kHz.")
        }
        .pickerStyle(.menu)

        Toggle(isOn: $settings.memoryWaitDip) {
          Text("Memory wait")
          Text("DIP SW1-6 on real hardware. Adds one wait state to main memory and text VRAM accesses, slowing the machine slightly. Off on a factory-default PC-8801.")
        }

        Picker("Extended RAM", selection: $settings.extramCards) {
          Text("None").tag(0)
          Text("128 KB").tag(1)
          Text("1 MB").tag(8)
        }
        .pickerStyle(.menu)

        Toggle(isOn: $settings.pcgEnabled) {
          Text("PCG-8800")
          Text("Programmable character generator with three-voice sound. Turn it off for software that misbehaves with it, or to see a game without its PCG characters.")
        }
      } footer: {
        Text("Applied on next reset.")
          .settingsDescriptionStyle()
      }
    }
    .formStyle(.grouped)
  }
}
