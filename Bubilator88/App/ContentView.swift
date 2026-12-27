import AppIntents
import SwiftUI
import UniformTypeIdentifiers
import Bubilator88Core
import Translation

extension UTType {
  static let d88  = UTType(filenameExtension: "d88")!
  static let d77  = UTType(filenameExtension: "d77")!
  static let disk2d  = UTType(filenameExtension: "2d")!
  static let disk2hd = UTType(filenameExtension: "2hd")!
  static let cmt  = UTType(filenameExtension: "cmt")!
  static let t88  = UTType(filenameExtension: "t88")!
  static let n80  = UTType(filenameExtension: "n80")!
  // Declared in Info.plist, so Finder offers the app for them too.
  static let cue  = UTType(importedAs: "com.goldenhawk.cdrwin-cuesheet")
  static let ccd  = UTType(importedAs: "com.elby.clonecd-control")
  static let lzh  = UTType(filenameExtension: "lzh")!
  static let lha  = UTType(filenameExtension: "lha")!
  static let cab  = UTType(filenameExtension: "cab")!
  static let rar  = UTType(filenameExtension: "rar")!
  static let sevenZip = UTType(filenameExtension: "7z")!
  static let m3u  = UTType(filenameExtension: "m3u")!
  static let m3u8 = UTType(filenameExtension: "m3u8")!
}

/// Collects the files of one drop, whose URLs arrive one by one.
@MainActor
private final class DroppedFiles {
  var urls: [URL] = []
}

private let diskFileTypes: [UTType] = [
  .d88, .d77, .disk2d, .disk2hd,   // disk images
  .m3u, .m3u8,                     // multi-disk playlist
  .zip, .lzh, .lha, .cab, .rar, .sevenZip  // archives
]

/// Extensions of files that hold a disk, as dropped on the screen.
private let diskExtensions: Set<String> = [
  "d88", "d77", "2d", "2hd",
  "zip", "lzh", "lha", "cab", "rar", "7z"
]

private let memoryImageFileTypes: [UTType] = [.n80]

private let cdFileTypes: [UTType] = [.cue, .ccd]

private let tapeFileTypes: [UTType] = [
  .cmt, .t88,                      // tape images
  .zip, .lzh, .lha, .cab, .rar, .sevenZip  // archives
]

// MARK: - ContentView

struct ContentView: View {
  @Bindable var viewModel: EmulatorViewModel
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  /// True while a drag carrying files hovers over the screen.
  @State private var isDropTargeted = false

  var body: some View {
    VStack(spacing: 0) {
      // Screen area — 640×400 base, scaled by windowScale
      ZStack {
        screenView
        KeyEventView(
          onKeyDown: { viewModel.keyDown($0) },
          onKeyUp: { viewModel.keyUp($0) },
          onTurbo: { viewModel.turboMode = $0 },
          onRomajiKeyDown: { viewModel.handleRomajiKeyDown($0) },
          onMouseMove: { viewModel.injectMouseMovement(dx: $0, dy: $1) },
          onMouseButton: { viewModel.setMouseButton(left: $0, right: $1) },
          onZoneMouseInput: { viewModel.playClickZoneMouseButton($0) },
          mouseCaptureEnabled: Settings.shared.mouseEnabled,
          mouseSensitivity: Settings.shared.mouseSensitivity,
          onCaptureChange: { viewModel.mouseCapturing = $0 }
        )
        .onChange(of: Settings.shared.mouseEnabled, initial: true) { _, newValue in
          viewModel.mouseModeEnabled = newValue
        }
        .onChange(of: Settings.shared.mouseJoyMode, initial: true) { _, newValue in
          viewModel.mouseJoyMode = newValue
        }
        .onChange(of: Settings.shared.instantReplayEnabled, initial: true) {
          viewModel.syncInstantReplaySettings()
        }
        .onChange(of: Settings.shared.instantReplayDurationSeconds) {
          viewModel.syncInstantReplaySettings()
        }
        if viewModel.clickZonesAvailable || viewModel.isEditingClickZones {
          GeometryReader { geo in
            ClickZoneOverlayView(viewModel: viewModel, fit: screenFit(for: geo.size))
          }
        }
        if viewModel.translationManager.isSessionActive {
          TranslationOverlayView(
            detectionRects: viewModel.translationManager.isOverlayVisible
              ? viewModel.translationManager.ocrDetectionRects
              : [],
            fit: screenFit(for:)
          )
          .opacity(viewModel.translationManager.isOverlayVisible ? 1 : 0)
          .translationTask(viewModel.translationManager.configuration) { session in
            viewModel.translationManager.setSession(session)
          }
        }
        // The transition sits on the view the `if` inserts, and the
        // animation on a container outside it; on the strip itself neither
        // would run. A fade only, with or without Reduce Motion.
        ZStack {
          if viewModel.isRewinding {
            VStack {
              Spacer()
              RewindStripView(viewModel: viewModel)
            }
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.15),
                       value: viewModel.rewindSnapshotCount)
            .transition(.opacity)
          }
        }
        .animation(.easeOut(duration: 0.2), value: viewModel.isRewinding)
        if viewModel.romajiInputEnabled && !viewModel.romajiPending.isEmpty {
          VStack {
            Spacer()
            RomajiOverlayView(pending: viewModel.romajiPending)
              .padding(.bottom, 16)
          }
          .allowsHitTesting(false)
          .transition(.opacity)
        }
      }
      .frame(
        minWidth: viewModel.isFullScreen ? nil : CGFloat(640 * viewModel.windowScale),
        maxWidth: viewModel.isFullScreen ? .infinity : CGFloat(640 * viewModel.windowScale),
        minHeight: viewModel.isFullScreen ? nil : CGFloat(400 * viewModel.windowScale),
        maxHeight: viewModel.isFullScreen ? .infinity : CGFloat(400 * viewModel.windowScale)
      )
      .background(Color.black)
      .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
        handleDiskDrop(providers: providers)
      }
      .overlay {
        if isDropTargeted {
          RoundedRectangle(cornerRadius: 6)
            .strokeBorder(Color.accentColor, lineWidth: 4)
            .padding(2)
            .allowsHitTesting(false)
            .transition(.opacity)
        }
      }
      .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isDropTargeted)

      if !viewModel.isFullScreen {
        statusBar
          .padding(.horizontal, 8)
          .padding(.vertical, 4)
          .frame(width: CGFloat(640 * viewModel.windowScale))
          .background(.bar)
      }
    }
    .overlay(alignment: .bottom) {
      if viewModel.isFullScreen && viewModel.showFullScreenOverlay
        && !viewModel.suppressesFullScreenOverlay {
        statusBar
          .frame(maxWidth: 1280)
          .padding(.horizontal, 16)
          .padding(.vertical, 8)
          .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 12))
          .padding(.bottom, 20)
          .transition(.opacity)
      }
    }
    .animation(.easeInOut(duration: 0.3), value: viewModel.showFullScreenOverlay)
    .onAppear {
      viewModel.loadROMs()
      // Before `start()`, so the machine never runs a frame of a cold boot
      // first; the toast waits until after it so `start()` cannot replace it.
      let resumeToast = viewModel.restoreResumeStateIfNeeded()
      // The cold boot in `EmulatorViewModel.init` ran before the settings
      // could reach Discord; a restored state has already said the same.
      viewModel.noteGameBooted()
      viewModel.renderScreen()
      // The widget request that launched the app may still be on its way.
      // Before `start()`: the output is held silent from the first sample,
      // since muting a running engine is itself a click.
      viewModel.expectLaunchStateRequest(restored: resumeToast != nil)
      viewModel.start()
      if let resumeToast { viewModel.showToast(resumeToast) }
      // Only now may Siri and Shortcuts act on the machine: an intent that
      // arrives earlier would save or mount over a machine with no ROMs.
      AppIntentsHost.viewModel = viewModel
      Bubilator88Shortcuts.updateAppShortcutParameters()
      // A `.b88script` double-clicked to launch the app is held until
      // here, so it plays only after ROMs + run loop are live.
      viewModel.consumePendingScript()
      // And a `.cue` / `.ccd` opened the same way.
      viewModel.consumePendingCD()
      // QUASI88-compatible command-line arguments, e.g.
      // `Bubilator88 -v2 game.d88 2`. Evaluated once at launch, and before any
      // `bubilator88://` URL — so if both are given, the URL wins.
      viewModel.requestLaunchFromCommandLine()
      // Same deferral for a `bubilator88://boot` URL that arrived
      // before the run loop was ready (cold launch).
      viewModel.consumePendingLaunch()
      // And a save slot the desktop widget asked for.
      viewModel.consumePendingStateLoad(atLaunch: true)
    }
    // `NotificationCenter.notifications` rather than `.onReceive`: these were
    // the view layer's only dependency on Combine.
    .task {
      for await _ in NotificationCenter.default.notifications(
        named: NSWindow.willEnterFullScreenNotification) {
        viewModel.isFullScreen = true
      }
    }
    .task {
      for await _ in NotificationCenter.default.notifications(
        named: NSWindow.willExitFullScreenNotification) {
        viewModel.showFullScreenOverlay = false
      }
    }
    .task {
      for await _ in NotificationCenter.default.notifications(
        named: NSWindow.didExitFullScreenNotification) {
        viewModel.isFullScreen = false
      }
    }
    .fileImporter(
      isPresented: $viewModel.showingDiskPicker,
      allowedContentTypes: diskFileTypes,
      // Drive 1&2 takes two files, one for each drive.
      allowsMultipleSelection: viewModel.diskPickerDrive == -1
    ) { result in
      if case .success(let urls) = result, let url = urls.first {
        OpenPanelFolders.shared.remember(file: url, for: .disk)
        if viewModel.diskPickerDrive == -1 {
          viewModel.openDisks(urls: urls, thenReset: viewModel.diskPickerResets)
        } else {
          viewModel.openDisk(url: url, drive: viewModel.diskPickerDrive)
        }
      }
    }
    .fileDialogDefaultDirectory(viewModel.showingDiskPicker ? OpenPanelFolders.shared.folder(for: .disk) : nil)
    // SwiftUI silently drops all but the last .fileImporter attached
    // to the same view. The tape picker therefore lives on an
    // invisible sibling view via .background.
    .background(
      Color.clear.fileImporter(
        isPresented: $viewModel.showingTapePicker,
        allowedContentTypes: tapeFileTypes,
        allowsMultipleSelection: false
      ) { result in
        if case .success(let urls) = result, let url = urls.first {
          OpenPanelFolders.shared.remember(file: url, for: .tape)
          viewModel.mountTape(url: url)
        }
      }
      .fileDialogDefaultDirectory(viewModel.showingTapePicker ? OpenPanelFolders.shared.folder(for: .tape) : nil)
    )
    .background(
      Color.clear.fileImporter(
        isPresented: $viewModel.showingCDPicker,
        allowedContentTypes: cdFileTypes,
        allowsMultipleSelection: false
      ) { result in
        if case .success(let urls) = result, let url = urls.first {
          OpenPanelFolders.shared.remember(file: url, for: .cd)
          viewModel.mountCD(url: url)
        }
      }
      .fileDialogDefaultDirectory(viewModel.showingCDPicker ? OpenPanelFolders.shared.folder(for: .cd) : nil)
    )
    .background(
      Color.clear.fileImporter(
        isPresented: $viewModel.showingMemoryImagePicker,
        allowedContentTypes: memoryImageFileTypes,
        allowsMultipleSelection: false
      ) { result in
        if case .success(let urls) = result, let url = urls.first {
          OpenPanelFolders.shared.remember(file: url, for: .memoryImage)
          viewModel.loadMemoryImage(url: url)
        }
      }
      .fileDialogDefaultDirectory(viewModel.showingMemoryImagePicker ? OpenPanelFolders.shared.folder(for: .memoryImage) : nil)
    )
    // Binding the pickerContext sum type directly keeps which picker is showing
    // and what it contains permanently consistent. `.sheet(item:)` rebuilds the
    // sheet whenever the item's id changes.
    .sheet(item: $viewModel.pickerContext) { context in
      switch context {
      case .multiImageD88(let disks, _, _, _, _):
        DiskImagePickerView(
          images: disks,
          onSelect: { viewModel.mountSelectedImage(index: $0) },
          onCancel: { viewModel.pickerContext = nil }
        )
      case .archiveEntries(let entries, _, _, _):
        ArchiveFilePickerView(
          entries: entries,
          onSelect: { viewModel.mountSelectedArchiveEntry(index: $0) },
          onCancel: { viewModel.pickerContext = nil }
        )
      }
    }
    .sheet(isPresented: $viewModel.showingSaveStateSheet) {
      SaveStateSheetView(viewModel: viewModel)
    }
    // Any dismissal goes through `cancelAIModelDownload()`, which also
    // resumes emulation if the download paused it.
    .sheet(item: Binding(
      get: { viewModel.aiModelDownload },
      set: { if $0 == nil { viewModel.cancelAIModelDownload() } }
    )) { _ in
      AIModelDownloadSheet(viewModel: viewModel)
    }
    .alert(
      viewModel.alertTitle,
      isPresented: $viewModel.alertIsPresented
    ) {
      Button("OK", role: .cancel) { }
    } message: {
      Text(viewModel.alertMessage)
    }
    .overlay(alignment: .bottom) {
      if let message = viewModel.currentToast {
        ToastView(message: message)
          .padding(.bottom, viewModel.isFullScreen ? 60 : 40)
          // Reduce Motion keeps the fade and drops the slide.
          .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
      }
    }
    .animation(.easeInOut(duration: 0.25), value: viewModel.currentToast != nil)
    // The title itself must stay "Bubilator88": AppDelegate finds the main
    // window by it.
    .navigationSubtitle(viewModel.mouseCapturing ? EmulatorViewModel.mouseReleaseHint : "")
    .background(TouchBarInstaller(viewModel: viewModel))
  }

  private func handleDiskDrop(providers: [NSItemProvider]) -> Bool {
    guard viewModel.checkAllowed(.media) else { return false }
    if providers.count == 2 { return handleDiskPairDrop(providers: providers) }
    guard providers.count == 1, let provider = providers.first else {
      viewModel.showToast(String(localized: "Drop one file at a time",
                                 comment: "Toast when several files are dropped on the screen"))
      return false
    }
    let acceptedExts = diskExtensions.union(["m3u", "m3u8", "n80", "cue", "ccd", "cmt", "t88"])
    _ = provider.loadObject(ofClass: URL.self) { url, _ in
      guard let url else { return }
      if url.pathExtension.lowercased() == "pat" {
        Task { @MainActor in viewModel.importCheatFile(url: url) }
        return
      }
      guard acceptedExts.contains(url.pathExtension.lowercased()) else {
        Task { @MainActor in
          viewModel.showToast(String(localized: "Unsupported file type: \(url.lastPathComponent)",
                                     comment: "Toast when a dropped file cannot be mounted"))
        }
        return
      }
      if url.pathExtension.lowercased() == "n80" {
        Task { @MainActor in viewModel.loadMemoryImage(url: url) }
        return
      }
      if ["cue", "ccd"].contains(url.pathExtension.lowercased()) {
        Task { @MainActor in viewModel.mountCD(url: url, cold: Settings.shared.coldBootOnDrop) }
        return
      }
      // An archive still goes to the disk drive: it could hold either.
      if ["cmt", "t88"].contains(url.pathExtension.lowercased()) {
        Task { @MainActor in viewModel.mountTape(url: url) }
        return
      }
      Task { @MainActor in viewModel.mountDroppedDisks(urls: [url]) }
    }
    return true
  }

  /// Two files dropped together: disks, one for each drive.
  private func handleDiskPairDrop(providers: [NSItemProvider]) -> Bool {
    let dropped = DroppedFiles()
    for provider in providers {
      _ = provider.loadObject(ofClass: URL.self) { url, _ in
        guard let url else { return }
        Task { @MainActor in
          dropped.urls.append(url)
          guard dropped.urls.count == 2 else { return }
          guard dropped.urls.allSatisfy({ diskExtensions.contains($0.pathExtension.lowercased()) }) else {
            viewModel.showToast(String(localized: "Drop one file at a time",
                                       comment: "Toast when several files are dropped on the screen"))
            return
          }
          viewModel.mountDroppedDisks(urls: dropped.urls)
        }
      }
    }
    return true
  }

  /// Where the emulator image sits in a container of `size`, matching the
  /// Metal view's fullscreen scaling mode.
  private func screenFit(for size: CGSize) -> ScreenFit {
    ScreenFit(container: size,
              mode: viewModel.isFullScreen ? Settings.shared.fullscreenScaling : .fit)
  }

  /// Tells Siri which disk the game on screen comes from. A separate empty
  /// view so that `.id` can rebuild the activity on every disk change
  /// without rebuilding the Metal view.
  private var screenActivity: some View {
    let path = viewModel.mountedDiskPath(drive: 0)
    return Color.clear
      .allowsHitTesting(false)
      .accessibilityHidden(true)
      .userActivity("com.bubio.Bubilator88.playing", isActive: path != nil) { activity in
        activity.title = viewModel.currentGameName
        activity.appEntityIdentifier = path.map {
          EntityIdentifier(for: DiskImageEntity.self, identifier: $0)
        }
      }
      .id(path)
      // The disks Siri can name in "Open … in Bubilator88" follow what is
      // mounted and the recent list, which a mount also updates.
      .onChange(of: viewModel.drive0Info?.id) { Bubilator88Shortcuts.updateAppShortcutParameters() }
      .onChange(of: viewModel.drive1Info?.id) { Bubilator88Shortcuts.updateAppShortcutParameters() }
  }

  @ViewBuilder
  private var screenView: some View {
    ZStack {
      MetalScreenViewWrapper(viewModel: viewModel)
      screenActivity
      switch viewModel.control.overlay {
      case .loadWave(let wave):
        overScreenImage { size in
          LoadWaveView(wave: wave, size: size) {
            viewModel.endOverlay(wave.id)
          }
        }
        .id(wave.id)
      case .dissolve(let session):
        overScreenImage { size in
          TimelineView(.animation) { ctx in
            let p = session.progress(at: ctx.date)
            ZStack {
              // Solid black behind the dissolving image so
              // (a) the frozen Metal view doesn't peek through
              // dispersed regions, and (b) when the dissolve
              // completes the screen reads as "fully gone"
              // instead of flashing back to the original.
              Color.black
              // Reduce Motion fades instead of scattering, as the load wave does.
              Image(nsImage: session.snapshot)
                .resizable()
                .interpolation(.none)
                .layerEffect(
                  ShaderLibrary.thanosDissolve(
                    .float2(Float(size.width), Float(size.height)),
                    .float(Float(reduceMotion ? 0 : p))
                  ),
                  maxSampleOffset: CGSize(width: 200, height: 200)
                )
                .opacity(reduceMotion ? 1 - p : 1)
            }
          }
        }
      case nil:
        EmptyView()
      }
    }
  }

  /// Lays `content` exactly over the screen image. It matches the Metal
  /// view's aspect fit (and integer scaling in fullscreen), so an overlay
  /// lines up with the displayed image and never stretches into the
  /// letterbox. `content` gets the image's size.
  private func overScreenImage(
    @ViewBuilder _ content: @escaping (CGSize) -> some View
  ) -> some View {
    GeometryReader { geo in
      let frame = screenFit(for: geo.size).imageFrame
      content(frame.size)
        .frame(width: frame.width, height: frame.height)
        .offset(x: frame.minX, y: frame.minY)
    }
    .allowsHitTesting(false)
  }

  private var statusBar: some View {
    HStack(spacing: 8) {
      // Boot Mode + CPU Clock (grouped)
      HStack(spacing: 4) {
        Menu {
          ForEach(EmulatorViewModel.BootMode.standardCases, id: \.self) { mode in
            Button(mode.rawValue) { viewModel.bootMode = mode }
          }
        } label: {
          Text(viewModel.bootMode.shortLabel)
            .bold()
        }
        .menuStyle(.borderlessButton)
        .fixedSize()

        Menu {
          Button("8 MHz") { viewModel.clock8MHz = true }
          Button("4 MHz") { viewModel.clock8MHz = false }
        } label: {
          Text(viewModel.activeClock8MHz ? "8MHz" : "4MHz")
            .monospacedDigit()
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
      }

      // Drive 2 + Drive 1 (real hardware order)
      HStack(spacing: 3) {
        driveLED(access: viewModel.drive1Access,
                 label: String(format: String(localized: "Drive %lld access lamp",
                                              comment: "Status bar drive LED accessibility label"), 2))
        driveMenu(drive: 1, name: viewModel.drive1Name, info: viewModel.drive1Info)
        driveLED(access: viewModel.drive0Access,
                 label: String(format: String(localized: "Drive %lld access lamp",
                                              comment: "Status bar drive LED accessibility label"), 1))
        driveMenu(drive: 0, name: viewModel.drive0Name, info: viewModel.drive0Info)
      }

      // Cassette tape (shown when enabled in Display settings)
      if Settings.shared.showTapeInStatusBar {
        tapeMenu
      }

      // CD-ROM (shown when enabled in Display settings)
      if Settings.shared.showCDInStatusBar {
        HStack(spacing: 3) {
          driveLED(access: viewModel.cdAccess,
                   label: String(localized: "CD-ROM access lamp",
                                 comment: "Status bar CD-ROM LED accessibility label"))
          cdMenu
        }
      }

      Spacer()

      // Mouse capture indicator (shown only while the host cursor is
      // captured for bus-mouse input). Control+Esc, or a tap of Command,
      // releases it.
      if viewModel.mouseCapturing {
        Image(systemName: "computermouse.fill")
          .symbolRenderingMode(.hierarchical)
          .foregroundStyle(Color.accentColor)
          .imageScale(.large)
          .help(String(localized: "Mouse captured — press Control+Esc or tap Command to release",
                       comment: "Status bar mouse capture indicator tooltip"))
          .accessibilityLabel(Text(String(localized: "Mouse captured",
                                          comment: "Status bar mouse capture indicator accessibility label")))
      }

      // Script playback indicator (shown only while a timeline script is playing)
      if viewModel.isPlayingScript {
        Button {
          viewModel.cancelScriptPlayback()
        } label: {
          Image(systemName: "play.diamond")
            .symbolRenderingMode(.hierarchical)
            .symbolEffect(.wiggle.byLayer, options: .repeat(.periodic(delay: 1.0)))
            .foregroundStyle(.green)
            .imageScale(.large)
            // A plain button hit-tests only the glyph; give it some slack.
            .contentShape(Rectangle().inset(by: -4))
        }
        .buttonStyle(.plain)
        .help(String(localized: "Stop script playback",
                     comment: "Status bar script playback button tooltip"))
        .accessibilityLabel(Text(String(localized: "Stop script playback",
                                        comment: "Status bar script playback button tooltip")))
      }

      // Operation-recording indicator (distinct from the red A/V record
      // dots and the green playback diamond: indigo "compose" glyph).
      if viewModel.isRecordingScript {
        Button {
          viewModel.stopScriptRecordingAndSave()
        } label: {
          Image(systemName: "square.and.pencil.circle.fill")
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(.indigo)
            .imageScale(.large)
            // A plain button hit-tests only the glyph; give it some slack.
            .contentShape(Rectangle().inset(by: -4))
        }
        .buttonStyle(.plain)
        .help(String(localized: "Stop recording and save script",
                     comment: "Status bar operation-recording button tooltip"))
        .accessibilityLabel(Text(String(localized: "Stop recording and save script",
                                        comment: "Status bar operation-recording button tooltip")))
      }

      // Recording indicator (shown only while recording)
      if viewModel.isRecording {
        Button {
          viewModel.stopRecording()
        } label: {
          Image(systemName: "record.circle.fill")
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(.red)
            .imageScale(.large)
            // A plain button hit-tests only the glyph; give it some slack.
            .contentShape(Rectangle().inset(by: -4))
        }
        .buttonStyle(.plain)
        .help(recordButtonTitle)
        .accessibilityLabel(Text(recordButtonTitle))
      }

      if viewModel.videoRecorder.isRecording {
        Button {
          viewModel.stopVideoRecording()
        } label: {
          Image(systemName: "video.circle.fill")
            .symbolRenderingMode(.hierarchical)
            .foregroundStyle(.red)
            .imageScale(.large)
            // A plain button hit-tests only the glyph; give it some slack.
            .contentShape(Rectangle().inset(by: -4))
        }
        .buttonStyle(.plain)
        .help(String(localized: "Stop video recording (speed locked at 1×)",
                     comment: "Status bar video record button tooltip"))
        .accessibilityLabel(Text(String(localized: "Stop video recording (speed locked at 1×)",
                                        comment: "Status bar video record button tooltip")))
      }

      // Volume slider (right-aligned, before translation icon)
      HStack(spacing: 4) {
        Image(systemName: "speaker.fill")
          .foregroundStyle(.secondary)
        Slider(
          value: $viewModel.volume,
          in: 0...1
        )
        .frame(width: 60)
        Image(systemName: "speaker.wave.3.fill")
          .foregroundStyle(.secondary)
      }
      .help(String(format: String(localized: "Volume: %lld%%",
                                  comment: "Volume slider tooltip"),
                   viewModel.volumePercent))

      Button {
        viewModel.toggleTranslation(!viewModel.translationManager.isEnabled)
      } label: {
        Image(systemName: "translate")
          .imageScale(.large)
          .foregroundStyle(viewModel.translationManager.isEnabled ? Color.accentColor : Color.secondary)
      }
      .buttonStyle(.borderless)
      .help("Translation Overlay (⌘T)")

      HStack(spacing: 4) {
        Text(String(format: "%.0f fps", viewModel.fps))
          .monospacedDigit()
          .foregroundStyle(.secondary)
          .frame(minWidth: 40, alignment: .trailing)
          .help(fpsTooltip)
        Circle()
          .fill(isRunningFast ? Color.orange :
            viewModel.wantsToRun ? Color.green : Color.gray)
          .frame(width: 8, height: 8)
          .accessibilityElement()
          .accessibilityLabel(Text("Emulation state",
                                   comment: "Status bar run-state dot accessibility label"))
          .accessibilityValue(runStateDescription)
      }
    }
    .font(.caption)
    .lineLimit(1)
  }

  /// Tooltip and spoken name of the audio/VGM record button.
  private var recordButtonTitle: String {
    viewModel.vgmRecorder.isRecording
      ? String(localized: "Stop VGM recording",
               comment: "Status bar record button tooltip while recording VGM")
      : String(localized: "Stop audio recording",
               comment: "Status bar record button tooltip")
  }

  /// Turbo held by the user, or a load being skipped.
  private var isRunningFast: Bool {
    viewModel.turboMode || (viewModel.wantsToRun && viewModel.isFastForwardingLoad)
  }

  /// Spoken value of the run-state dot, which otherwise shows the state
  /// only by colour (orange, green, gray).
  private var runStateDescription: Text {
    if isRunningFast {
      return Text("Turbo", comment: "Status bar run-state dot accessibility value")
    }
    return viewModel.wantsToRun
      ? Text("Running", comment: "Status bar run-state dot accessibility value")
      : Text("Stopped", comment: "Status bar run-state dot accessibility value")
  }

  /// Tooltip for the status bar fps readout: the VSYNC rate the machine is
  /// actually pacing to, plus the memory wait DIP state.
  private var fpsTooltip: String {
    let monitor = Settings.shared.monitorType == .khz24 ? "24 kHz" : "15 kHz"
    let wait = Settings.shared.memoryWaitDip
      ? String(localized: "Memory wait: On", comment: "Status bar fps tooltip")
      : String(localized: "Memory wait: Off", comment: "Status bar fps tooltip")
    guard viewModel.targetFrameRate > 0 else {
      return String(format: String(localized: "VSYNC rate \u{2014} %@",
                                   comment: "Status bar fps tooltip"), wait)
    }
    return String(format: String(localized: "VSYNC: %.2f Hz (%@ monitor) \u{2014} %@",
                                 comment: "Status bar fps tooltip"),
                  viewModel.targetFrameRate, monitor, wait)
  }

  private func driveMenu(drive: Int, name: String?, info: MountedDiskInfo?) -> some View {
    let fileName = drive == 0 ? viewModel.drive0FileName : viewModel.drive1FileName

    return Menu {
      Text("Drive \(drive + 1)").disabled(true)
      Divider()
      Button("Mount...") {
        viewModel.showDiskPicker(drive: drive)
      }
      .modifierKeyAlternate(.option) {
        Button("Mount and Reset...") {
          viewModel.showDiskPicker(drive: drive, thenReset: true)
        }
      }
      Button("Eject") {
        viewModel.ejectDisk(drive: drive)
      }
      .disabled(name == nil)

      Toggle("Write Protect", isOn: Binding(
        get: { drive == 0 ? viewModel.drive0WriteProtected : viewModel.drive1WriteProtected },
        set: { viewModel.setWriteProtect(drive: drive, protected: $0) }
      ))
      .disabled(name == nil)

      if name != nil, let fileName {
        Divider()
        Text(fileName).disabled(true)
      }

      if let info {
        DiskImagePicker(viewModel: viewModel, drive: drive, info: info)
      }

    } label: {
      HStack(spacing: 3) {
        Image("FloppyDiskSymbol")
          .foregroundStyle(name == nil ? .tertiary : .secondary)
        Text(name ?? "Empty")
          .lineLimit(1)
          .truncationMode(.tail)
          .foregroundStyle(name == nil ? .tertiary : .secondary)
      }
    }
    .menuStyle(.borderlessButton)
    .help("Drive \(drive + 1)")
  }

  @ViewBuilder
  private var cdMenu: some View {
    Menu {
      Text(viewModel.cdName).disabled(true)

      Divider()

      Button {
        viewModel.showingCDPicker = true
      } label: {
        Label("Open...", systemImage: "doc")
      }

      Button {
        viewModel.ejectCD()
      } label: {
        Label("Eject", systemImage: "eject")
      }
      .disabled(!viewModel.isCDMounted)
    } label: {
      HStack(spacing: 3) {
        Image(systemName: "opticaldisc")
          .foregroundStyle(viewModel.isCDMounted ? .secondary : .tertiary)
        Text(viewModel.cdName)
          .lineLimit(1)
          .truncationMode(.tail)
          .foregroundStyle(viewModel.isCDMounted ? .secondary : .tertiary)
      }
    }
    .menuStyle(.borderlessButton)
    .help("CD-ROM")
  }

  /// Tooltip detail: the tape name, with its position once one is mounted.
  /// Kept a single string so the tooltip stays the one `Tape: %@` catalog key.
  private var tapeTooltipDetail: String {
    viewModel.isTapeMounted
      ? "\(viewModel.tapeName) : \(viewModel.tapePositionLabel)" : viewModel.tapeName
  }

  @ViewBuilder
  private var tapeMenu: some View {
    let loaded = viewModel.isTapeMounted
    Menu {
      Text(viewModel.tapeName).disabled(true)

      Divider()

      Button {
        viewModel.showingTapePicker = true
      } label: {
        Label("Open...", systemImage: "doc")
      }

      Toggle("Auto Boot", isOn: viewModel.tapeAutoBootBinding)

      Button {
        viewModel.rewindTape()
      } label: {
        Label("Rewind", systemImage: "backward.end")
      }
      .disabled(!loaded)

      Button {
        viewModel.ejectTape()
      } label: {
        Label("Eject", systemImage: "eject")
      }
      .disabled(!loaded)
    } label: {
      HStack(spacing: 3) {
        Image("CassetteSymbol")
        if loaded {
          // Lowest priority: the tooltip carries the same figure, so this is
          // the first thing to give way when the bar runs short of room.
          Text(viewModel.tapePositionLabel)
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .layoutPriority(-1)
        }
      }
    }
    .menuStyle(.borderlessButton)
    .help("Tape: \(tapeTooltipDetail)")
  }

  /// A drive access lamp. It shows activity only by colour, so it carries
  /// a spoken name and a lit/unlit value for VoiceOver.
  private func driveLED(access: Bool, label: String) -> some View {
    Circle()
      .fill(access ? Color.red : Color.gray)
      .frame(width: 8, height: 8)
      .animation(access ? nil : .easeOut(duration: 0.2), value: access)
      .accessibilityElement()
      .accessibilityLabel(Text(label))
      .accessibilityValue(access
        ? Text("Lit", comment: "Status bar access lamp accessibility value")
        : Text("Unlit", comment: "Status bar access lamp accessibility value"))
  }

}
