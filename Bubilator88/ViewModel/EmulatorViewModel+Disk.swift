import SwiftUI
import UniformTypeIdentifiers
import Bubilator88Core

// MARK: - ROM Loading & Disk Operations

extension EmulatorViewModel {

  // MARK: - ROM Loading

  /// Load ROMs from Application Support directory.
  ///
  /// The files are read first and handed to the machine in one emulation queue
  /// block. Usually the loop is stopped (a reset, a launch), but a launch or a
  /// script that finds no ROMs loaded calls this before stopping it, and a
  /// debugger window or an AI tool may use the machine either way.
  func loadROMs() {
    let appSupport = FileManager.default.urls(
      for: .applicationSupportDirectory, in: .userDomainMask
    ).first!.appending(component: "Bubilator88")

    // Create directory if needed
    try? FileManager.default.createDirectory(at: appSupport, withIntermediateDirectories: true)

    let roms = BIOSFiles.load(from: appSupport)
    // Develop menu overrides, loaded over whatever the user supplied.
    var overrides: [(PC88.ROM, [UInt8])] = []
    if forceBuiltInFont {
      overrides.append((.font, builtInFont))
    }
    if forceBuiltInKanji {
      for rom in [PC88.ROM.kanji1, .kanji2] {
        if let data = BIOSFiles.loadSubstitute(for: rom) {
          overrides.append((rom, data))
        }
      }
    }
    let dictionary = BIOSFiles.loadDictionary(from: appSupport)
    // YM2608 rhythm WAV samples: Application Support first, else bundled.
    let rhythms = RhythmSamples.load(userDirectory: forceBuiltInRhythm ? nil : appSupport)
    let extRAMCards = Settings.shared.extramCards

    fontGlyphs = emu.sync { s in
      for (rom, data) in roms + overrides {
        s.pc88.loadROM(rom, data: data)
      }
      if let dictionary {
        s.pc88.loadDictionaryROM(dictionary)
      }
      // Install extended RAM (capacity from Settings; default 128KB) only when
      // the capacity changes: installing replaces the contents, which the RESET
      // key keeps on real hardware. A power cycle clears them in the core.
      if s.pc88.extRAMCards != extRAMCards {
        s.pc88.installExtRAM(cards: extRAMCards, banksPerCard: 4)
      }
      for rhythm in rhythms {
        s.pc88.loadRhythmSample(index: rhythm.index, data: rhythm.samples,
                                sampleRate: rhythm.sampleRate)
      }
      return (0...255).flatMap { s.pc88.glyph(for: UInt8($0)) }
    }

    if roms.contains(where: { $0.0 == .n88Basic }) {
      romLoaded = true
    } else {
      showAlert(
        title: String(localized: "ROM Not Found", comment: ""),
        message: "N88.ROM not found in \(appSupport.path)"
      )
    }
  }

  // MARK: - Drive state types

  /// Which drive to mount into. A typed form of the legacy `Int` taken by
  /// `mountDisk(url:drive:)`, which removes the `-1` magic value.
  enum MountTarget {
    case drive(Int)
    case both  // Mount 0&1 mode (formerly drive == -1)

    static func from(legacy drive: Int) -> MountTarget {
      drive == -1 ? .both : .drive(drive)
    }
  }

  /// A snapshot of one drive's display and state. A transient value object for
  /// rewriting several properties as one action on mount, switch or eject.
  nonisolated struct DriveState {
    /// `nil` when the drive is empty.
    let name: String?
    let fileName: String?
    let info: MountedDiskInfo?
    let writeProtected: Bool

    static let empty =
      DriveState(name: nil, fileName: nil, info: nil, writeProtected: false)
  }

  /// Updates all of a drive's display properties — name, fileName, info and
  /// writeProtected — in one function. Collapses the scattered
  /// `if drive == 0 { drive0X = ... } else ...` and makes the intended SwiftUI
  /// Observable invalidation explicit.
  func applyDriveState(_ state: DriveState, drive: Int) {
    // A new disk starts with nothing unsaved.
    diskWriteBackFailed[drive] = false
    if drive == 0 {
      drive0Name = state.name
      drive0FileName = state.fileName
      drive0Info = state.info
      drive0WriteProtected = state.writeProtected
    } else {
      drive1Name = state.name
      drive1FileName = state.fileName
      drive1Info = state.info
      drive1WriteProtected = state.writeProtected
    }
    syncActiveCheats()
    // A machine that booted with drive 1 empty takes its game from the first
    // disk put in.
    if drive == 0, bootDiskFile == nil { noteBootDisk() }
    // Whoever changed the disk has seen to the message on the screen.
    diskTimer.markAnswered()
  }

  /// Take the file in drive 1 as the game, or none with a CD in, which boots
  /// before the disk. Call it wherever the machine is reset, after the drives
  /// show what it boots from.
  func noteBootDisk(cache: DiskCacheManager = .shared) {
    guard !isCDMounted, let info = drive0Info else {
      bootDiskFile = nil
      return
    }
    // A disk from an archive comes back from a save state as its cached copy
    // alone; it goes by the archive all the same. Looked up here rather than
    // in `ClickZoneDiskKey`: control zones and cheats have entries saved
    // under the copy's name.
    let archivePath = info.originArchiveURL == nil
      ? info.sourceURL.flatMap(cache.originalArchivePath(forCachedFile:)) : nil
    bootDiskFile = archivePath.map { URL(filePath: $0).lastPathComponent }
      ?? ClickZoneDiskKey(info: info).fileName
  }

  // MARK: - Disk Operations

  /// Open a D88 disk image file (or archive containing D88 files) and mount it.
  /// Multi-image D88 files trigger an image selection sheet.
  /// Archives with multiple D88 files trigger an archive file picker.
  /// The legacy `drive == -1` triggers "Mount 0&1" mode, converted internally to
  /// `MountTarget.both`.
  func mountDisk(url: URL, drive: Int) {
    mountDisk(url: url, target: MountTarget.from(legacy: drive))
  }

  /// Type-safe entry point. Its only job is reading the file and dispatching
  /// between archive and direct; the actual mounting is delegated to
  /// `mountArchive` or `mountDirectD88`.
  ///
  /// Returns false when nothing was mounted: the file could not be read or
  /// parsed (an alert has said so). A picker that opens returns true.
  @discardableResult
  func mountDisk(url: URL, target: MountTarget) -> Bool {
    // The file may be the one in a drive: have it current before reading.
    diskWriteBackScheduler.flushAll()
    if M3UPlaylist.isPlaylist(url) {
      return mountM3U(url: url, target: target)
    }
    let accessing = url.startAccessingSecurityScopedResource()
    defer { if accessing { url.stopAccessingSecurityScopedResource() } }
    guard let data = try? Data(contentsOf: url) else {
      presentDiskLoadErrorAlert(fileName: url.lastPathComponent, reason: .unreadable)
      return false
    }
    Settings.shared.addRecentFile(url: url, kind: .disk)

    if let entries = ArchiveExtractor.extractDiskImages(data) {
      return mountArchive(url: url, data: data, entries: entries, target: target)
    } else {
      return mountDirectD88(url: url, data: data, target: target)
    }
  }

  /// Shows the panel that picks a disk for `drive` (-1: both). `thenReset`
  /// resets the machine once the disk is in, whatever Auto Boot says.
  func showDiskPicker(drive: Int, thenReset: Bool = false) {
    diskPickerDrive = drive
    diskPickerResets = thenReset
    showingDiskPicker = true
  }

  /// A file chosen for a single drive. When it holds several images, the sheet
  /// that picks one finishes the job.
  func openDisk(url: URL, drive: Int) {
    guard mountDisk(url: url, target: .drive(drive)) else { return }
    resetAfterPickedMount()
  }

  /// The reset of Mount and Reset..., held back while a sheet still asks which
  /// image to mount.
  private func resetAfterPickedMount() {
    guard diskPickerResets, pickerContext == nil else { return }
    diskPickerResets = false
    reset()
  }

  /// One or two files chosen with Drive 1&2 > Mount... or from Recent Files:
  /// mounts them in both drives, then resets when Disk > Auto Boot is on, so
  /// the machine boots from them.
  ///
  /// Not with a CD in: the reset would boot the CD again, and the disk is
  /// most likely one the running CD title asked for. Nor while operations are
  /// being recorded: the mount is a step of the recording, which a reset
  /// would discard.
  func openDisks(urls: [URL]) {
    guard mountDisks(urls: urls), Settings.shared.diskAutoBoot,
          !isCDMounted, !isRecordingScript else { return }
    reset()
  }

  /// One or two disk images dropped on the screen: mounts them in both drives,
  /// then power-cycles the machine when Settings say so, so it boots from them.
  func mountDroppedDisks(urls: [URL]) {
    guard mountDisks(urls: urls), Settings.shared.coldBootOnDrop else { return }
    reset(cold: true)
  }

  // MARK: - Two-file mount path

  /// Mounts one file with Mount 0&1, or two files with one in each drive.
  /// Returns false when nothing was mounted; the user has been told why.
  @discardableResult
  func mountDisks(urls: [URL]) -> Bool {
    switch urls.count {
    case 0:
      return false
    case 1:
      return mountDisk(url: urls[0], target: .both)
    case 2:
      return mountDiskPair(Self.inDriveOrder(urls))
    default:
      showToast(String(localized: "Up to two disks can be mounted at a time",
                       comment: "Toast when more than two disk files are opened or dropped"))
      return false
    }
  }

  /// Files chosen together in the order they go into the drives: by name, as
  /// Finder sorts them, because the panel and a drop give no useful order.
  /// Files of the same name go by their folders.
  nonisolated static func inDriveOrder(_ urls: [URL]) -> [URL] {
    urls.sorted {
      let names = ($0.deletingPathExtension().lastPathComponent,
                   $1.deletingPathExtension().lastPathComponent)
      let order = names.0.localizedStandardCompare(names.1)
      return (order == .orderedSame ? $0.path.localizedStandardCompare($1.path) : order)
        == .orderedAscending
    }
  }

  /// Mounts the first image of each file. Both are read before either is
  /// mounted, so a bad file leaves the drives as they were.
  private func mountDiskPair(_ urls: [URL]) -> Bool {
    // The files may be the ones in the drives: have them current before reading.
    diskWriteBackScheduler.flushAll()
    let accessed = urls.filter { $0.startAccessingSecurityScopedResource() }
    defer { accessed.forEach { $0.stopAccessingSecurityScopedResource() } }
    var mounts: [(Int) -> Void] = []
    for url in urls {
      guard let mount = prepareFirstImage(url: url) else { return false }
      mounts.append(mount)
    }
    for (drive, mount) in mounts.enumerated() { mount(drive) }
    Settings.shared.addRecentFile(url: urls[0], companion: urls[1], kind: .disk)
    return true
  }

  /// Reads a D88 or an archive and returns what mounts its first image in a
  /// given drive. nil, after an alert, when it holds no disk.
  private func prepareFirstImage(url: URL) -> ((Int) -> Void)? {
    let fileName = url.lastPathComponent
    guard let data = try? Data(contentsOf: url) else {
      presentDiskLoadErrorAlert(fileName: fileName, reason: .unreadable)
      return nil
    }
    if let entries = ArchiveExtractor.extractDiskImages(data) {
      guard !entries.isEmpty else {
        presentDiskLoadErrorAlert(fileName: fileName, reason: .emptyArchive)
        return nil
      }
      guard let flattened = makeFlattenedArchiveInfo(
        archiveURL: url, entries: entries,
        cacheDir: cacheDirectory(archiveURL: url, data: data, entries: entries),
        cache: DiskCacheManager.shared,
        fileName: url.deletingPathExtension().lastPathComponent, imageIndex: 0
      ) else {
        presentDiskLoadErrorAlert(fileName: fileName, reason: .notD88)
        return nil
      }
      return { self.mountFlattened(flattened.info, disk: flattened.images[0], drive: $0) }
    }
    let disks = D88Disk.parseAll(data: Array(data))
    guard !disks.isEmpty else {
      presentDiskLoadErrorAlert(fileName: fileName,
                                reason: classifyDiskLoadFailure(data: Array(data)))
      return nil
    }
    return { self.mountDiskImage(disks[0], allImages: disks, imageIndex: 0, url: url, drive: $0) }
  }

  // MARK: - Archive mount path

  /// The folder an archive's disks are extracted to. If it cannot be created,
  /// says so and returns nil: the mount carries on from memory, and write-back
  /// falls through to the ModifiedDisks fallback.
  private func cacheDirectory(archiveURL: URL, data: Data, entries: [ArchiveEntry]) -> URL? {
    do {
      return try DiskCacheManager.shared.ensureCached(archiveURL: archiveURL, archiveData: data,
                                                      entries: entries)
    } catch {
      showAlert(
        title: String(localized: "Disk Cache Unavailable", comment: ""),
        message: error.localizedDescription
      )
      return nil
    }
  }

  private func mountArchive(url: URL, data: Data,
                            entries: [ArchiveEntry], target: MountTarget) -> Bool {
    guard !entries.isEmpty else {
      presentDiskLoadErrorAlert(fileName: url.lastPathComponent, reason: .emptyArchive)
      return false
    }
    let cache = DiskCacheManager.shared
    let cacheDir = cacheDirectory(archiveURL: url, data: data, entries: entries)
    switch target {
    case .both:
      return mountArchiveBoth(url: url, entries: entries, cacheDir: cacheDir, cache: cache)
    case .drive(let drive):
      if entries.count == 1 {
        let entry = entries[0]
        let entryURL = cacheDir.flatMap {
          cache.cachedEntryURL(in: $0, entryName: entry.path)
        }
        return mountDiskData(Array(cache.resolvedData(for: entry, in: cacheDir)),
                             name: entry.filename, drive: drive,
                             sourceURL: entryURL, archiveEntryName: entry.path,
                             originArchiveURL: url)
      } else {
        // Multiple D88 files in archive → show archive file picker
        pickerContext = .archiveEntries(entries: entries, archiveURL: url,
                                        cacheDir: cacheDir, drive: drive)
        diskPickerDrive = drive
      }
    }
    return true
  }

  /// Mount 0&1: flatten all D88 images across archive entries, place
  /// images[0] on drive 0 and images[1] on drive 1. False when no entry
  /// parsed as a disk, so nothing was mounted.
  private func mountArchiveBoth(url: URL, entries: [ArchiveEntry],
                                cacheDir: URL?, cache: DiskCacheManager) -> Bool {
    let fileName = url.deletingPathExtension().lastPathComponent
    guard let flattened = makeFlattenedArchiveInfo(
      archiveURL: url, entries: entries, cacheDir: cacheDir, cache: cache,
      fileName: fileName, imageIndex: 0
    ) else { return false }
    let first = flattened.info
    mountFlattened(first, disk: flattened.images[0], drive: 0)
    if flattened.images.count >= 2 {
      mountFlattened(first.withImageIndex(1), disk: flattened.images[1], drive: 1)
    } else {
      ejectDisk(drive: 1)
    }
    return true
  }

  /// Launch-path mount of one image of an archive's flattened list: the same as
  /// Mount 0&1 puts there, plus the recent-files record `mountDiskExplicit` makes.
  func mountLaunchedArchiveImage(_ info: MountedDiskInfo, disk: D88Disk, drive: Int) {
    mountFlattened(info, disk: disk, drive: drive)
    if let archive = info.originArchiveURL {
      Settings.shared.addRecentFile(url: archive, kind: .disk)
    }
  }

  /// Mounts `disk`, the image `info.currentImageIndex` of a flattened archive
  /// list.
  private func mountFlattened(_ info: MountedDiskInfo, disk: D88Disk, drive: Int) {
    let index = info.currentImageIndex
    diskWriteBackScheduler.flushNow(drive: drive)
    emu.sync { s in
      s.pc88.mountDisk(drive: drive, disk: disk)
    }
    clearRewindBuffer()
    applyDriveState(
      DriveState(name: info.imageNames[index], fileName: info.fileName, info: info,
                 writeProtected: disk.writeProtected),
      drive: drive
    )
    recordDiskMountIfNeeded(drive: drive)
  }

  /// Flattens the D88 images of every archive entry into one list, remembering
  /// for each image which cached file holds it and at which position. Used by
  /// Mount 0&1 and by its save-state restore, so both write back to the same
  /// place. Returns the parsed images alongside, for mounting the first ones;
  /// the info itself keeps none. nil when no entry parsed as a disk.
  func makeFlattenedArchiveInfo(
    archiveURL: URL, entries: [ArchiveEntry],
    cacheDir: URL?, cache: DiskCacheManager,
    fileName: String, imageIndex: Int
  ) -> (info: MountedDiskInfo, images: [D88Disk])? {
    var images: [D88Disk] = []
    var names: [String] = []
    var sources: [MountedDiskInfo.ImageSource] = []
    var groups: [DiskImageGroup] = []
    for entry in entries {
      let disks = D88Disk.parseAll(data: Array(cache.resolvedData(for: entry, in: cacheDir)))
      let baseName = (entry.filename as NSString).deletingPathExtension
      let entryURL = cacheDir.flatMap { cache.cachedEntryURL(in: $0, entryName: entry.path) }
      groups.append(DiskImageGroup(d88FileName: baseName,
                                   startIndex: images.count, count: disks.count))
      for (local, disk) in disks.enumerated() {
        images.append(disk)
        names.append(disk.name.isEmpty ? baseName : disk.name)
        sources.append(.init(url: entryURL, localIndex: local))
      }
    }
    guard !images.isEmpty else { return nil }
    let index = min(max(0, imageIndex), images.count - 1)
    let info = MountedDiskInfo(sourceURL: sources[index].url, archiveEntryName: nil,
                               originArchiveURL: archiveURL,
                               imageNames: names,
                               currentImageIndex: index, fileName: fileName,
                               imageGroups: groups, imageSources: sources)
    return (info, images)
  }

  // MARK: - Direct .d88 mount path

  private func mountDirectD88(url: URL, data: Data, target: MountTarget) -> Bool {
    let disks = D88Disk.parseAll(data: Array(data))
    guard !disks.isEmpty else {
      presentDiskLoadErrorAlert(
        fileName: url.lastPathComponent,
        reason: classifyDiskLoadFailure(data: Array(data))
      )
      return false
    }

    switch target {
    case .both:
      mountDiskImage(disks[0], allImages: disks, imageIndex: 0, url: url, drive: 0)
      if disks.count >= 2 {
        mountDiskImage(disks[1], allImages: disks, imageIndex: 1, url: url, drive: 1)
      } else {
        ejectDisk(drive: 1)
      }
    case .drive(let drive):
      if disks.count == 1 {
        mountDiskImage(disks[0], allImages: disks, imageIndex: 0, url: url, drive: drive)
      } else {
        pickerContext = .multiImageD88(disks: disks, sourceURL: url,
                                       archiveEntryName: nil,
                                       originArchiveURL: nil, drive: drive)
        diskPickerDrive = drive
      }
    }
    return true
  }

  // MARK: - M3U playlist mount path

  /// Mount disks listed in an `.m3u` playlist. Each non-empty, non-comment
  /// line is a disk image path — absolute, `~`-relative, or relative to the
  /// playlist's own directory. The first entry goes to drive 0 and the
  /// second to drive 1 (Mount 0&1), matching how a 2-disk game boots.
  ///
  /// Each entry is mounted as its own independent source file (its own
  /// `sourceURL` + local image index), NOT flattened into a shared image
  /// list. This keeps disk write-back correct: `DiskWriteBackIO.writeBank`
  /// writes the current image index into `sourceURL`, so a per-file index
  /// must address a bank that actually exists in that file.
  private func mountM3U(url: URL, target: MountTarget) -> Bool {
    let accessing = url.startAccessingSecurityScopedResource()
    defer { if accessing { url.stopAccessingSecurityScopedResource() } }
    guard let entryURLs = M3UPlaylist.entryURLs(contentsOf: url) else {
      presentDiskLoadErrorAlert(fileName: url.lastPathComponent, reason: .unreadable)
      return false
    }
    guard !entryURLs.isEmpty else {
      presentDiskLoadErrorAlert(fileName: url.lastPathComponent, reason: .emptyArchive)
      return false
    }
    Settings.shared.addRecentFile(url: url, kind: .disk)

    // Mount one playlist entry as an independent source file. Multi-image
    // entries mount their first image; the user can switch within that
    // drive via the existing image menu. Returns false on read/parse fail.
    func mountEntry(_ fileURL: URL, drive: Int) -> Bool {
      guard let data = try? Data(contentsOf: fileURL) else { return false }
      let disks = D88Disk.parseAll(data: Array(data))
      guard !disks.isEmpty else { return false }
      mountDiskImage(disks[0], allImages: disks, imageIndex: 0,
                     url: fileURL, drive: drive)
      return true
    }

    switch target {
    case .both:
      guard mountEntry(entryURLs[0], drive: 0) else {
        presentDiskLoadErrorAlert(
          fileName: entryURLs[0].lastPathComponent,
          reason: classifyM3UEntryFailure(entryURLs[0])
        )
        return false
      }
      if entryURLs.count >= 2, mountEntry(entryURLs[1], drive: 1) {
        // drive 1 mounted from the second entry
      } else {
        ejectDisk(drive: 1)
      }
    case .drive(let drive):
      if !mountEntry(entryURLs[0], drive: drive) {
        presentDiskLoadErrorAlert(
          fileName: entryURLs[0].lastPathComponent,
          reason: classifyM3UEntryFailure(entryURLs[0])
        )
        return false
      }
    }
    return true
  }

  /// Classify why an `.m3u` entry could not be mounted (file missing vs. not
  /// a valid disk image) so the alert message is accurate.
  private func classifyM3UEntryFailure(_ fileURL: URL) -> DiskLoadFailureReason {
    guard let data = try? Data(contentsOf: fileURL) else { return .unreadable }
    return classifyDiskLoadFailure(data: Array(data))
  }

  /// Mount a D88 from raw bytes (extracted from archive).
  /// `drive` must be 0 or 1 (not -1; Mount 0&1 is handled by the caller).
  /// Returns as `mountDisk(url:target:)` does.
  private func mountDiskData(_ data: [UInt8], name: String, drive: Int,
                             sourceURL: URL?, archiveEntryName: String? = nil,
                             originArchiveURL: URL? = nil) -> Bool {
    let disks = D88Disk.parseAll(data: data)
    guard !disks.isEmpty else {
      presentDiskLoadErrorAlert(
        fileName: name,
        reason: classifyDiskLoadFailure(data: data)
      )
      return false
    }
    if disks.count == 1 {
      let disk = disks[0]
      let fileName = (name as NSString).deletingPathExtension
      let imageNames = disks.map { $0.name.isEmpty ? fileName : $0.name }
      let groups = [DiskImageGroup(d88FileName: fileName, startIndex: 0, count: disks.count)]
      mountDiskImageDirect(DirectMountRequest(
        disk: disk, name: imageNames[0], drive: drive,
        imageNames: imageNames, imageIndex: 0,
        sourceURL: sourceURL, archiveEntryName: archiveEntryName,
        originArchiveURL: originArchiveURL,
        fileName: fileName, imageGroups: groups
      ))
    } else {
      // Multi-image D88 inside archive → show image picker
      pickerContext = .multiImageD88(disks: disks,
                                     sourceURL: sourceURL,
                                     archiveEntryName: archiveEntryName,
                                     originArchiveURL: originArchiveURL,
                                     drive: drive)
      diskPickerDrive = drive
    }
    return true
  }

  /// Parameters for `mountDiskImageDirect`. Collecting nine arguments into a
  /// struct rules out omitted and transposed arguments, and keeps the call sites
  /// readable.
  struct DirectMountRequest {
    let disk: D88Disk
    let name: String
    let drive: Int
    let imageNames: [String]
    let imageIndex: Int
    let sourceURL: URL?
    let archiveEntryName: String?
    let originArchiveURL: URL?
    let fileName: String
    let imageGroups: [DiskImageGroup]
  }

  /// Mount a parsed D88Disk directly to a specific drive with full metadata.
  private func mountDiskImageDirect(_ req: DirectMountRequest) {
    diskWriteBackScheduler.flushNow(drive: req.drive)
    emu.sync { s in
      s.pc88.mountDisk(drive: req.drive, disk: req.disk)
    }
    clearRewindBuffer()
    let info = MountedDiskInfo(sourceURL: req.sourceURL,
                               archiveEntryName: req.archiveEntryName,
                               originArchiveURL: req.originArchiveURL,
                               imageNames: req.imageNames,
                               currentImageIndex: req.imageIndex,
                               fileName: req.fileName, imageGroups: req.imageGroups)
    applyDriveState(
      DriveState(name: req.name, fileName: req.fileName, info: info,
                 writeProtected: req.disk.writeProtected),
      drive: req.drive
    )
    recordDiskMountIfNeeded(drive: req.drive)
  }

  /// Mount the selected file from an archive.
  func mountSelectedArchiveEntry(index: Int) {
    guard index >= 0, index < pendingArchiveEntries.count else { return }
    let entry = pendingArchiveEntries[index]
    let cache = DiskCacheManager.shared
    let entryURL = pendingArchiveCacheDir.flatMap {
      cache.cachedEntryURL(in: $0, entryName: entry.path)
    }
    let bytes = Array(cache.resolvedData(for: entry, in: pendingArchiveCacheDir))
    let archiveURL = pendingArchiveURL
    // Close the archive picker. If the D88 inside is multi-image, mountDiskData
    // raises `.multiImageD88` again, swapping in the other picker.
    pickerContext = nil
    guard mountDiskData(bytes, name: entry.filename, drive: diskPickerDrive,
                        sourceURL: entryURL, archiveEntryName: entry.path,
                        originArchiveURL: archiveURL) else { return }
    resetAfterPickedMount()
  }

  /// Mount the selected image from a multi-image D88 file.
  func mountSelectedImage(index: Int) {
    guard case .multiImageD88(let disks, let url, let entryName, let originArchive, _)
      = pickerContext,
      index >= 0, index < disks.count else { return }
    let disk = disks[index]
    pickerContext = nil
    mountDiskImage(disk, allImages: disks, imageIndex: index, url: url,
                   drive: diskPickerDrive, archiveEntryName: entryName,
                   originArchiveURL: originArchive)
    resetAfterPickedMount()
  }

  /// Builds the `MountedDiskInfo` for a single `.d88` source.
  ///
  /// Centralizes the image names (falling back to `fileName #i` for an empty
  /// name), the single `DiskImageGroup`, and the index clamping rule, so that
  /// manual mounts (`mountDiskImage`), save-state restore
  /// (`reconstructDiskInfo`) and post-playback rebuilds
  /// (`rebuildDriveInfoFromScript`) all share them.
  nonisolated func makeDirectDiskInfo(allImages: [D88Disk], fileName: String, imageIndex: Int,
                                      sourceURL: URL?, archiveEntryName: String? = nil,
                                      originArchiveURL: URL? = nil) -> MountedDiskInfo {
    let imageNames = allImages.enumerated().map { i, d in
      d.name.isEmpty ? (allImages.count > 1 ? "\(fileName) #\(i)" : fileName) : d.name
    }
    let groups = [DiskImageGroup(d88FileName: fileName, startIndex: 0, count: allImages.count)]
    let index = min(max(0, imageIndex), max(0, allImages.count - 1))
    return MountedDiskInfo(sourceURL: sourceURL, archiveEntryName: archiveEntryName,
                           originArchiveURL: originArchiveURL,
                           imageNames: imageNames,
                           currentImageIndex: index, fileName: fileName,
                           imageGroups: groups)
  }

  /// Mount entry point with an explicit imageIndex, used only by URL scheme
  /// launches (`bubilator88://boot`).
  ///
  /// Unlike `mountDisk(url:drive:)` it never presents a picker sheet, because the
  /// caller (`performLaunch`) has already validated `disks` and `imageIndex` in
  /// its validation phase. See docs/develop/URL_SCHEME.md, "設計判断".
  ///
  /// For a disk extracted from an archive, `url` is the entry's cached copy and
  /// `originArchiveURL` the archive; the recent-files list records the archive.
  func mountDiskExplicit(disks: [D88Disk], imageIndex: Int, url: URL, drive: Int,
                         archiveEntryName: String? = nil, originArchiveURL: URL? = nil) {
    mountDiskImage(disks[imageIndex], allImages: disks, imageIndex: imageIndex, url: url,
                   drive: drive, archiveEntryName: archiveEntryName,
                   originArchiveURL: originArchiveURL)
    Settings.shared.addRecentFile(url: originArchiveURL ?? url, kind: .disk)
  }

  private func mountDiskImage(_ disk: D88Disk, allImages: [D88Disk], imageIndex: Int,
                              url: URL?, drive: Int, archiveEntryName: String? = nil,
                              originArchiveURL: URL? = nil) {
    // For non-archive paths, use the source URL as the display name.
    // For archive-derived paths, prefer the original archive name (cache dir
    // names like "abc123-456" are not user-friendly).
    let fileName: String = {
      if let archiveURL = originArchiveURL {
        return archiveURL.deletingPathExtension().lastPathComponent
      }
      return url?.deletingPathExtension().lastPathComponent ?? "Disk"
    }()
    let info = makeDirectDiskInfo(allImages: allImages, fileName: fileName,
                                  imageIndex: imageIndex, sourceURL: url,
                                  archiveEntryName: archiveEntryName,
                                  originArchiveURL: originArchiveURL)
    let displayName = info.imageNames[info.currentImageIndex]
    diskWriteBackScheduler.flushNow(drive: drive)
    emu.sync { s in
      s.pc88.mountDisk(drive: drive, disk: disk)
    }
    clearRewindBuffer()
    applyDriveState(
      DriveState(name: displayName, fileName: fileName, info: info,
                 writeProtected: disk.writeProtected),
      drive: drive
    )
    recordDiskMountIfNeeded(drive: drive)
  }

  /// Switch to a different disk image within the same source file. An empty
  /// drive takes it from the file of `source`. false when it could not.
  @discardableResult
  func switchDiskImage(drive: Int, index: Int, from source: MountedDiskInfo? = nil) -> Bool {
    guard let info = (drive == 0 ? drive0Info : drive1Info) ?? source,
          index >= 0, index < info.imageCount else { return false }
    // Commit the guest's writes to the file first: the file, not a copy kept
    // from mount time, is where the next image comes from.
    diskWriteBackScheduler.flushNow(drive: drive)
    // The file is stale when the last write-back failed; re-reading it would
    // replace the written image with the old one.
    guard !diskWriteBackFailed[drive] else {
      showAlert(
        title: String(localized: "Disk Image Switch Failed", comment: ""),
        message: String(localized: "The last write to the disk could not be saved, so the image was not switched.", comment: "")
      )
      return false
    }
    guard let disk = loadImage(info.source(at: index)) else {
      showAlert(
        title: String(localized: "Disk Image Switch Failed", comment: ""),
        message: String(localized: "The disk image could not be read from its file.", comment: "")
      )
      return false
    }
    emu.sync { s in
      s.pc88.mountDisk(drive: drive, disk: disk)
    }
    clearRewindBuffer()
    // A flattened list also moves `sourceURL` to the entry holding the image.
    var updated = info.imageSources != nil ? info.withImageIndex(index, keepingID: true) : info
    updated.currentImageIndex = index
    let displayName = info.imageNames[index]
    applyDriveState(
      DriveState(name: displayName, fileName: info.fileName, info: updated,
                 writeProtected: disk.writeProtected),
      drive: drive
    )
    // `ScriptRecorder` is otherwise only touched on the emulation thread
    // (key events ride the input queue), so main-thread recording of a disk
    // operation goes through the queue.
    // For a flattened list the flat index means nothing to the file the script
    // mounted, so record the per-file position as a fresh swap instead.
    if info.imageSources != nil {
      // No URL (cache unavailable) means the mount was not recorded either.
      if let path = updated.writeBackTarget.url?.path {
        let local = updated.writeBackTarget.localIndex
        emu.sync { $0.script.recorder?.diskSwap(drive: drive, path: path, image: local) }
      }
    } else {
      emu.sync { $0.script.recorder?.diskSelect(drive: drive, image: index) }
    }
    return true
  }

  /// Reads one image back from the file that holds it. nil when there is no
  /// file (the cache was unavailable) or it no longer parses.
  func loadImage(_ source: MountedDiskInfo.ImageSource) -> D88Disk? {
    guard let url = source.url, let data = try? Data(contentsOf: url) else { return nil }
    let disks = D88Disk.parseAll(data: [UInt8](data))
    return disks.indices.contains(source.localIndex) ? disks[source.localIndex] : nil
  }

  /// Toggle the write-protect flag on the disk mounted in the specified drive.
  /// No-op when the drive is empty.
  func toggleWriteProtect(drive: Int) {
    setWriteProtect(drive: drive, protected: !(drive == 0 ? drive0WriteProtected : drive1WriteProtected))
  }

  /// Set the write-protect flag on the disk mounted in the specified drive.
  /// No-op when the drive is empty.
  func setWriteProtect(drive: Int, protected newValue: Bool) {
    let name = drive == 0 ? drive0Name : drive1Name
    guard name != nil else { return }
    emu.sync { s in
      s.pc88.setWriteProtect(drive: drive, protected: newValue)
    }
    if drive == 0 {
      drive0WriteProtected = newValue
    } else {
      drive1WriteProtected = newValue
    }
  }

  func ejectDisk(drive: Int) {
    diskWriteBackScheduler.flushNow(drive: drive)
    emu.sync { s in
      s.pc88.ejectDisk(drive: drive)
    }
    clearRewindBuffer()
    applyDriveState(.empty, drive: drive)
    emu.sync { $0.script.recorder?.diskEject(drive: drive) }
    // FDD boot is always the default; no need to revert to ROM boot
    // (eject confirmation not shown)
  }

  /// Open a recent file entry, one disk or a pair, as Drive 1&2 > Mount... does.
  func mountRecentFile(_ entry: RecentDiskEntry) {
    guard let urls = entry.resolveURLs() else {
      Settings.shared.removeRecentFile(entry, kind: .disk)
      showAlert(
        title: String(localized: "File Error", comment: ""),
        message: String(
          localized:           "File no longer accessible. If this disk had written-back save data, you can recover it via Disk > Export Cached Disks...",
          comment: ""
        )
      )
      return
    }
    openDisks(urls: urls)
  }

  // MARK: - Cache Export

  /// Implements the "Export Extracted Cache…" menu item. Opens a folder chooser
  /// and copies, with the orphan filter on or off according to the checkbox in
  /// the accessory view.
  func exportCachedDisks() {
    guard let result = CacheExportPanel.run() else { return }

    do {
      let (exported, skipped) = try DiskCacheManager.shared.exportCachedDisks(
        to: result.destination,
        orphansOnly: result.orphansOnly
      )
      let title: String
      let message: String
      if exported == 0 {
        title = String(localized: "No Disks Exported", comment: "")
        if result.orphansOnly && skipped > 0 {
          message = String(
            localized:             "No orphan disks were found (all cached disks still have their original archive).",
            comment: ""
          )
        } else {
          message = String(localized: "There are no cached disks to export.", comment: "")
        }
      } else {
        title = String(localized: "Export Complete", comment: "")
        let fmt = String(localized: "Exported %d disk(s).", comment: "")
        message = String(format: fmt, exported)
      }
      showAlert(title: title, message: message)
    } catch {
      showAlert(
        title: String(localized: "Export Failed", comment: ""),
        message: error.localizedDescription
      )
    }
  }

  // MARK: - Blank Disk Creation

  /// Show save panel and create a formatted blank D88 disk image.
  func createBlankDisk() {
    let panel = NSSavePanel()
    panel.title = String(localized: "Create Blank Disk", comment: "Save panel title")
    panel.nameFieldStringValue = "Blank.d88"
    // There is no system UTType for D88, so fall back to plain data rather than
    // force-unwrapping. Matches how PIOFlowPane guards its own UTType lookup.
    panel.allowedContentTypes = [UTType(filenameExtension: "d88") ?? .data]

    // Disk type picker + BASIC FAT init checkbox as accessory view
    let typePopup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 200, height: 26), pullsDown: false)
    typePopup.addItems(withTitles: ["2D (320KB)", "2DD (640KB)", "2HD (1.2MB)"])
    typePopup.selectItem(at: 1)  // default: 2DD

    let label = NSTextField(labelWithString: String(localized: "Disk Type:", comment: "Blank disk type label"))
    label.sizeToFit()
    let labelWidth = max(70, label.frame.width)

    let fatCheckbox = NSButton(
      checkboxWithTitle: String(
        localized:         "Initialize as N88-BASIC disk",
        comment: "Blank disk FAT init checkbox"
      ),
      target: nil,
      action: nil
    )
    fatCheckbox.state = .on
    fatCheckbox.sizeToFit()
    let checkboxWidth = max(fatCheckbox.frame.width, CGFloat(labelWidth) + 208)

    let containerWidth = max(checkboxWidth + 8, CGFloat(labelWidth) + 216)
    let container = NSView(frame: NSRect(x: 0, y: 0, width: containerWidth, height: 64))
    label.frame = NSRect(x: 4, y: 34, width: labelWidth, height: 20)
    typePopup.frame = NSRect(x: labelWidth + 8, y: 32, width: 200, height: 26)
    fatCheckbox.frame = NSRect(x: 4, y: 6, width: checkboxWidth, height: 20)
    container.addSubview(label)
    container.addSubview(typePopup)
    container.addSubview(fatCheckbox)
    panel.accessoryView = container

    panel.begin { [weak self] response in
      guard response == .OK, let url = panel.url else { return }
      let diskType: D88Disk.DiskType
      switch typePopup.indexOfSelectedItem {
      case 0:  diskType = .twoD
      case 2:  diskType = .twoHD
      default: diskType = .twoDD
      }
      let initFAT = fatCheckbox.state == .on
      let diskName = url.deletingPathExtension().lastPathComponent
      let disk = D88Disk.createFormatted(type: diskType, name: diskName, initBasicFAT: initFAT)
      guard let data = disk.serialize() else {
        self?.showAlert(
          title: String(localized: "Disk Error", comment: ""),
          message: String(localized: "Failed to create blank disk", comment: "")
        )
        return
      }
      do {
        try Data(data).write(to: url)
        // Mount into the first empty drive so creating a blank disk
        // doesn't clobber whatever the user already has loaded.
        // Fall back to drive 0 only when both drives are occupied.
        let targetDrive: Int = {
          if self?.drive0Info == nil { return 0 }
          if self?.drive1Info == nil { return 1 }
          return 0
        }()
        self?.mountDisk(url: url, drive: targetDrive)
      } catch {
        self?.showAlert(
          title: String(localized: "Disk Error", comment: ""),
          message: error.localizedDescription
        )
      }
    }
  }

  // MARK: - Disk Load Failure Reporting

  /// Why a disk image could not be loaded. Used to pick a user-facing
  /// explanation for the disk-load error alert.
  enum DiskLoadFailureReason {
    case unreadable         // File could not be read from disk at all.
    case emptyArchive       // Archive extracted but contains no D88 images.
    case t88TapeImage       // File is actually a T88 PC-8801 tape image.
    case notD88             // File is not a D88 and not a recognized archive.
  }

  /// Inspect the raw bytes of a file the user tried to mount to classify
  /// *why* D88 parsing failed, so the alert can give a specific hint
  /// rather than a generic "can't load" message.
  private func classifyDiskLoadFailure(data: [UInt8]) -> DiskLoadFailureReason {
    // Common foot-gun #1: a PC-8801 tape image renamed to .d88. The T88
    // file format starts with the literal "PC-8801 Tape Image(T88)"
    // string in ASCII, so sniff that first — T88 headers can otherwise
    // incidentally pass the D88-header heuristic below because the NUL
    // after "T88)" lands at offset 0x17.
    let t88Signature: [UInt8] = Array("PC-8801 Tape Image(T88)".utf8)
    if data.count >= t88Signature.count &&
      Array(data.prefix(t88Signature.count)) == t88Signature {
      return .t88TapeImage
    }

    return .notD88
  }

  /// Show a disk-load failure alert via the unified notification system.
  private func presentDiskLoadErrorAlert(fileName: String, reason: DiskLoadFailureReason) {
    let title = String(localized: "Can't Load Disk Image", comment: "Disk load failure alert title")
    let bodyFormat: String
    switch reason {
    case .unreadable:
      bodyFormat = String(
        localized:         "\"%@\" could not be read. The file may be missing, unreadable, or on a disconnected volume.",
        comment: "Disk load failure: file unreadable"
      )
    case .emptyArchive:
      bodyFormat = String(
        localized:         "\"%@\" is an archive, but it does not contain any D88 disk images.",
        comment: "Disk load failure: archive contains no D88"
      )
    case .t88TapeImage:
      bodyFormat = String(
        localized:         "\"%@\" is a PC-8801 tape image (T88), not a D88 disk image. Bubilator88 does not support T88 files.",
        comment: "Disk load failure: file is a T88 tape image"
      )
    case .notD88:
      bodyFormat = String(
        localized:         "\"%@\" is not a valid D88 disk image. The header is missing or the file is corrupted.",
        comment: "Disk load failure: file is not a D88"
      )
    }
    showAlert(title: title, message: String(format: bodyFormat, fileName))
  }
}

// MARK: - Disk Write-Back (Phase 1: write-through for standalone .d88)

extension EmulatorViewModel {

  /// Entry point called from `SubSystem.onDiskWritten`.
  ///
  /// It is called from the emulation thread, so it always hops to the MainActor
  /// before touching the scheduler, which is `@MainActor`.
  nonisolated func diskDirtyNotification(drive: Int) {
    Task { @MainActor [weak self] in
      self?.diskWriteBackScheduler.schedule(drive: drive)
    }
  }

  /// The actual write, called by the scheduler. Assumes the main thread.
  func performDiskWriteBack(drive: Int) {
    // Take the snapshot and test-and-clear dirty in **one `emu.sync`**.
    // Doing them as two separate syncs lets a write in between set dirty=true,
    // only for the later `dirty = false` to swallow it — the known Phase 2 race.
    //
    // Clearing dirty up front means a write that arrives while this one is in
    // flight is guaranteed to be written back on the scheduler's next firing.
    // dirty is restored only if the write fails.
    let snapshot: [UInt8]? = emu.sync { s in s.pc88.takeDirtyDiskImage(drive: drive) }
    guard let bankBytes = snapshot else { return }

    let info = (drive == 0 ? drive0Info : drive1Info)
    let target = info?.writeBackTarget
    let sourceURL = target?.url
    let imageIndex = target?.localIndex ?? 0

    // Choose the write-back destination.
    // Since Phase 2, sourceURL points at the cached .d88 even for archive-backed
    // disks, so both cases can be written the same way.
    // - Write to sourceURL when there is one
    // - Otherwise fall back to the recovery directory
    guard let writeURL = sourceURL else {
      diskWriteBackFailed[drive] = true
      DiskWriteBackIO.writeBankToRecovery(
        bankBytes: bankBytes,
        fileName: info?.fileName ?? "disk\(drive)",
        drive: drive,
        recoveryDir: DiskWriteBackIO.defaultRecoveryDirectory
      )
      return
    }

    do {
      try DiskWriteBackIO.writeBank(bankBytes: bankBytes,
                                    imageIndex: imageIndex,
                                    url: writeURL)
      diskWriteBackFailed[drive] = false
    } catch {
      diskWriteBackFailed[drive] = true
      // Write failed: restore dirty so it can be retried, and fall back to recovery.
      emu.sync { s in
        s.pc88.markDiskDirty(drive: drive)
      }
      DiskWriteBackIO.writeBankToRecovery(
        bankBytes: bankBytes,
        fileName: info?.fileName ?? "disk\(drive)",
        drive: drive,
        recoveryDir: DiskWriteBackIO.defaultRecoveryDirectory
      )
      showAlert(
        title: String(localized: "Disk Write Failed", comment: ""),
        message: error.localizedDescription
      )
    }
  }
}
