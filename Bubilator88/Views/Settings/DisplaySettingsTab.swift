import Bubilator88Core
import SwiftUI
import Translation

struct DisplaySettingsTab: View {
  let viewModel: EmulatorViewModel
  @Environment(Settings.self) private var settings
  @State private var availableLanguages: [TranslationLanguage] = TranslationLanguage.defaultList

  private func scalingDescription(_ mode: FullscreenScaling) -> LocalizedStringKey {
    switch mode {
    case .fit:
      "Fill the screen as much as possible while maintaining aspect ratio."
    case .integer:
      "Pixel-perfect display with black borders. No scaling artifacts."
    case .aspect43:
      "Stretch vertically by 1.2 to match the pixel shape of 4:3 monitors. Edges stay sharp."
    }
  }

  var body: some View {
    // `@Environment` hands back the object, not bindings; this is the
    // Observation-era way to get `$settings` back inside the body.
    @Bindable var settings = settings
    Form {
      Section("Fullscreen") {
        Picker("Scaling Mode", selection: $settings.fullscreenScaling) {
          Text("Fit to Screen").tag(FullscreenScaling.fit)
          Text("Integer Scaling").tag(FullscreenScaling.integer)
          Text("Correct Aspect Ratio (4:3)").tag(FullscreenScaling.aspect43)
        }
        .pickerStyle(.radioGroup)
        Text(scalingDescription(settings.fullscreenScaling))
          .settingsDescriptionStyle()
      }

      Section("AI Upscale Models") {
        ForEach(AIModelStore.downloadableModels, id: \.name) { model in
          downloadableModelRow(model)
        }
        Text("Downloaded the first time its filter is selected.")
          .settingsDescriptionStyle()
      }

      Section("Translation Overlay") {
        Picker("Target Language", selection: $settings.translationTargetLanguage) {
          ForEach(availableLanguages, id: \.identifier) { lang in
            Text(lang.localizedName).tag(lang.identifier)
          }
        }
        .pickerStyle(.menu)
        .onChange(of: settings.translationTargetLanguage) {
          guard viewModel.translationManager.isSessionActive else { return }
          viewModel.translationManager.hardReset()
          viewModel.toggleTranslation(true)
        }
        Text("Translates Japanese text detected on screen. Requires language download in System Settings.")
          .settingsDescriptionStyle()
      }

      Section("Status Bar") {
        Toggle("Show Tape Icon", isOn: $settings.showTapeInStatusBar)
        Toggle("Show CD Icon", isOn: $settings.showCDInStatusBar)
      }

      Section {
        Toggle("Play dissolve animation on reset", isOn: $settings.resetAnimationEnabled)
        Toggle("Play wave animation on state load", isOn: $settings.loadAnimationEnabled)
      }
    }
    .formStyle(.grouped)
    .task {
      availableLanguages = await TranslationLanguage.fetchAvailable()
    }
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

struct TranslationLanguage: Identifiable {
  let identifier: String
  let localizedName: String
  var id: String { identifier }

  /// Fallback list before async API call completes.
  static let defaultList: [TranslationLanguage] = [
    TranslationLanguage(identifier: "en-Latn-US", localizedName: "English (Latin, United States)")
  ]

  /// Fetch languages available for ja→X translation via LanguageAvailability API.
  ///
  /// `@concurrent` so `LanguageAvailability` (non-Sendable) stays confined to a
  /// background executor. Plain `nonisolated` is not enough under approachable
  /// concurrency: the function would inherit the caller's (main actor)
  /// isolation and the instance would still have to cross it.
  @concurrent nonisolated static func fetchAvailable() async -> [TranslationLanguage] {
    let availability = LanguageAvailability()
    let japanese = Locale.Language(identifier: "ja")
    let supported = await availability.supportedLanguages
    var results: [TranslationLanguage] = []

    for lang in supported {
      guard lang != japanese else { continue }
      let status = await availability.status(from: japanese, to: lang)
      guard status != .unsupported else { continue }
      let identifier = lang.maximalIdentifier
      let name = Locale.current.localizedString(forIdentifier: identifier) ?? identifier
      results.append(TranslationLanguage(identifier: identifier, localizedName: name))
    }

    return results.sorted { $0.localizedName < $1.localizedName }
  }
}
