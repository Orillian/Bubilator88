import SwiftUI

/// Disk Menu
struct DiskCommands: Commands {
  let viewModel: EmulatorViewModel

  /// A Recent Files submenu: each entry opens with `open`, and the last item
  /// clears the list.
  private func recentFilesMenu(_ kind: Settings.RecentFileKind,
                               open: @escaping (RecentDiskEntry) -> Void) -> some View {
    let entries = Settings.shared.recentFiles(kind)
    return Menu("Recent Files") {
      if entries.isEmpty {
        Text("No Recent Files")
      } else {
        ForEach(entries) { entry in
          Button(entry.menuTitle) { open(entry) }
        }
        Divider()
        Button {
          Settings.shared.clearRecentFiles(kind: kind)
        } label: {
          Label("Clear Recent Files", systemImage: "trash")
        }
      }
    }
  }

  @ViewBuilder
  private func driveSubmenu(drive: Int) -> some View {
    let label = drive + 1
    let name = drive == 0 ? viewModel.drive0Name : viewModel.drive1Name
    let fileName = drive == 0 ? viewModel.drive0FileName : viewModel.drive1FileName
    let info = drive == 0 ? viewModel.drive0Info : viewModel.drive1Info
    let shortcut: KeyEquivalent = drive == 0 ? "1" : "2"

    Menu {
      Button {
        viewModel.showDiskPicker(drive: drive)
      } label: {
        Label("Mount...", systemImage: "opticaldiscdrive")
      }
      .keyboardShortcut(shortcut, modifiers: .command)
      // Holding Option turns Mount... into Mount and Reset... (⌥⌘1, ⌥⌘2).
      .modifierKeyAlternate(.option) {
        Button {
          viewModel.showDiskPicker(drive: drive, thenReset: true)
        } label: {
          Label("Mount and Reset...", systemImage: "opticaldiscdrive")
        }
      }

      Button {
        viewModel.ejectDisk(drive: drive)
      } label: {
        Label("Eject", systemImage: "eject")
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
      Label("Drive \(label)", image: "FloppyDisk")
    }
  }

  var body: some Commands {
    CommandMenu("Disk") {
      Group {
        // Drive 1 submenu
        driveSubmenu(drive: 0)

        // Drive 2 submenu
        driveSubmenu(drive: 1)

        Divider()

        Menu {
          Button {
            viewModel.showDiskPicker(drive: -1)
          } label: {
            Label("Mount...", systemImage: "opticaldiscdrive")
          }
          .keyboardShortcut("3", modifiers: .command)
          // ⌥⌘3, as for the single drives.
          .modifierKeyAlternate(.option) {
            Button {
              viewModel.showDiskPicker(drive: -1, thenReset: true)
            } label: {
              Label("Mount and Reset...", systemImage: "opticaldiscdrive")
            }
          }

          Button {
            viewModel.ejectDisk(drive: 0)
            viewModel.ejectDisk(drive: 1)
          } label: {
            Label("Eject", systemImage: "eject")
          }
          .disabled(viewModel.drive0Name == nil && viewModel.drive1Name == nil)
        } label: {
          Label("Drive 1&2", image: "FloppyDisk")
        }

        recentFilesMenu(.disk) { viewModel.mountRecentFile($0) }

        // In one group with the two items it applies to.
        Toggle("Auto Boot", isOn: Binding(
          get: { Settings.shared.diskAutoBoot },
          set: { Settings.shared.diskAutoBoot = $0 }
        ))

        Divider()

        Button {
          viewModel.createBlankDisk()
        } label: {
          Label("Create Blank Disk...", systemImage: "plus.circle")
        }
        .keyboardShortcut("n", modifiers: [.command, .shift])

        Button {
          viewModel.exportCachedDisks()
        } label: {
          Label("Export Cached Disks...", systemImage: "square.and.arrow.up")
        }
      }
      .disabled(!viewModel.allows(.media))
    }

    CommandMenu("Tape") {
      Group {
        Text(viewModel.tapeName).disabled(true)

        Divider()

        Button {
          viewModel.showingTapePicker = true
        } label: {
          Label {
            Text("Open...")
          } icon: {
            Image("Cassete")
          }
        }
        .keyboardShortcut("t", modifiers: [.command, .shift])

        Toggle("Auto Boot", isOn: viewModel.tapeAutoBootBinding)

        Button {
          viewModel.rewindTape()
        } label: {
          Label("Rewind", systemImage: "backward.end")
        }
        .disabled(!viewModel.isTapeMounted)

        Button {
          viewModel.ejectTape()
        } label: {
          Label("Eject", systemImage: "eject")
        }
        .disabled(!viewModel.isTapeMounted)

        Divider()

        recentFilesMenu(.tape) { viewModel.mountRecentTape($0) }
      }
      .disabled(!viewModel.allows(.media))
    }

    CommandMenu("CD") {
      Group {
        Text(viewModel.cdName).disabled(true)

        Divider()

        Button {
          viewModel.showingCDPicker = true
        } label: {
          Label("Open...", systemImage: "opticaldisc")
        }

        Button {
          viewModel.ejectCD()
        } label: {
          Label("Eject", systemImage: "eject")
        }
        .disabled(!viewModel.isCDMounted)

        Divider()

        recentFilesMenu(.cd) { viewModel.mountRecentCD($0) }
      }
      .disabled(!viewModel.allows(.media))
    }
  }
}

/// The image list of a mounted multi-image disk, as inline pickers.
///
/// The system draws the checkmark for the current image, so no "✓" text or
/// leading spaces are needed. With several source files, each file gets its own
/// titled section; they share one selection, so only the current image is checked.
struct DiskImagePicker: View {
  let viewModel: EmulatorViewModel
  let drive: Int
  let info: MountedDiskInfo

  var body: some View {
    let selection = Binding(
      get: { info.currentImageIndex },
      set: { viewModel.switchDiskImage(drive: drive, index: $0) }
    )
    let multiGroup = info.imageGroups.count > 1
    ForEach(info.imageGroups, id: \.startIndex) { group in
      if multiGroup {
        Section(group.d88FileName) { picker(group: group, selection: selection) }
      } else {
        picker(group: group, selection: selection)
      }
    }
  }

  private func picker(group: DiskImageGroup, selection: Binding<Int>) -> some View {
    // An optional selection: a group that does not hold the current image
    // reports nil, so it has no check and no tag-less selection to warn about.
    let current = Binding<Int?>(
      get: {
        (group.startIndex..<group.startIndex + group.count).contains(selection.wrappedValue)
          ? selection.wrappedValue : nil
      },
      set: { if let index = $0 { selection.wrappedValue = index } }
    )
    return Picker("Image", selection: current) {
      ForEach(0..<group.count, id: \.self) { offset in
        let index = group.startIndex + offset
        Text(verbatim: info.imageNames[index]).tag(Optional(index))
      }
    }
    .pickerStyle(.inline)
    .labelsHidden()
  }
}
