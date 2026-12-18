import SwiftUI

struct SaveStateSheetView: View {
  let viewModel: EmulatorViewModel
  @Environment(\.dismiss) private var dismiss
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  @State private var entries: [SaveSlotEntry] = []
  @State private var query = ""

  private let columns = [
    GridItem(.adaptive(minimum: 200, maximum: 260), spacing: 12)
  ]

  private var isSave: Bool { viewModel.saveStateSheetMode == .save }

  /// The sort order, remembered separately for the Save and Load sheets.
  private var sort: SaveSlotSort {
    get { isSave ? Settings.shared.saveSheetSort : Settings.shared.loadSheetSort }
    nonmutating set {
      if isSave {
        Settings.shared.saveSheetSort = newValue
      } else {
        Settings.shared.loadSheetSort = newValue
      }
    }
  }

  private var sections: [SaveSlotSection] {
    SaveSlotList.sections(
      entries: entries, query: query, sort: sort,
      hidesEmpty: !isSave, currentGame: viewModel.currentGameName)
  }

  var body: some View {
    VStack(spacing: 0) {
      Text(isSave ? "Save State" : "Load State")
        .font(.headline)
        .padding(.top, 16)
        .padding(.bottom, 12)

      HStack(spacing: 8) {
        // Cells slide to their new places; switching to or from By Game
        // regroups them into separate grids, so those cells fade instead.
        Picker("Sort", selection: Binding(get: { sort }, set: { newValue in
          withAnimation(reduceMotion ? nil : .smooth(duration: 0.35)) { sort = newValue }
        })) {
          Text("Slot Number").tag(SaveSlotSort.number)
          Text("Newest First").tag(SaveSlotSort.recent)
          Text("Oldest First").tag(SaveSlotSort.oldest)
          Text("By Game").tag(SaveSlotSort.game)
          if isSave {
            Text("Empty Slots First").tag(SaveSlotSort.emptyFirst)
          }
        }
        .labelsHidden()
        .fixedSize()
        // Focused on open, so typing narrows the list without a click.
        SearchField(text: $query,
                    placeholder: String(localized: "Search"),
                    focusOnAppear: true,
                    onEscapeWhenEmpty: { dismiss() })
      }
      .padding(.horizontal, 16)
      .padding(.bottom, 12)

      Divider()

      ScrollView {
        if sections.isEmpty {
          Text("No Matching States")
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity)
            .padding(.top, 60)
        }
        LazyVStack(alignment: .leading, spacing: 12) {
          ForEach(sections, id: \.title) { section in
            if sort == .game {
              Text(section.title ?? String(localized: "Other"))
                .font(.subheadline.bold())
                .lineLimit(1)
                .truncationMode(.middle)
            }
            LazyVGrid(columns: columns, spacing: 12) {
              ForEach(section.slots, id: \.slot) { entry in
                SlotCell(viewModel: viewModel, entry: entry, sort: sort) {
                  if isSave {
                    viewModel.saveState(slot: entry.slot)
                  } else {
                    viewModel.loadState(slot: entry.slot)
                  }
                  dismiss()
                }
              }
            }
          }
        }
        .padding(16)
      }

      Divider()

      HStack {
        Spacer()
        Button("Cancel") {
          dismiss()
        }
        .keyboardShortcut(.cancelAction)
      }
      .padding(12)
    }
    .frame(width: 580, height: 520)
    .onAppear { entries = viewModel.saveSlotEntries() }
    .onChange(of: viewModel.saveStateRevision) { entries = viewModel.saveSlotEntries() }
  }
}

// MARK: - Slot Cell

private struct SlotCell: View {
  let viewModel: EmulatorViewModel
  let entry: SaveSlotEntry
  /// Watched only to drop the hover state when the cells move: a cell that
  /// slides out from under a still pointer gets no hover-exit event.
  let sort: SaveSlotSort
  let action: () -> Void

  private var slot: Int { entry.slot }
  private var hasData: Bool { !entry.isEmpty }
  private var isLoad: Bool { viewModel.saveStateSheetMode == .load }
  private var isEnabled: Bool { !(isLoad && !hasData) }

  @State private var isHovered = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private let cellAspect: CGFloat = 160.0 / 100.0  // 8:5 like PC-8801 screen

  var body: some View {
    Button(action: action) {
      ZStack(alignment: .bottom) {
        // Background: thumbnail or empty placeholder
        if let thumb = viewModel.slotThumbnail(slot) {
          Image(nsImage: thumb)
            .resizable()
            .interpolation(.low)
            .aspectRatio(cellAspect, contentMode: .fill)
        } else {
          Rectangle()
            .fill(Color.black.opacity(0.7))
            .aspectRatio(cellAspect, contentMode: .fill)
            .overlay {
              Text("Empty")
                .font(.title3)
                .foregroundStyle(.white.opacity(0.3))
            }
        }

        // Info overlay with glass background
        HStack(spacing: 4) {
          Text("Slot \(slot)")
            .font(.caption.bold())
            .foregroundStyle(Color(nsColor: .labelColor))

          if hasData {
            Text(slotDateString)
              .font(.caption2)
              .foregroundStyle(Color(nsColor: .secondaryLabelColor))

            if let diskNames = slotDiskNames {
              Spacer(minLength: 2)
              Text(diskNames)
                .font(.caption2.bold())
                .foregroundStyle(Color(nsColor: .labelColor))
                .lineLimit(1)
                .truncationMode(.tail)
            }
          }

          Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .frame(maxWidth: .infinity)
        .glassEffect(.regular.tint(.black.opacity(0.3)),
                     in: UnevenRoundedRectangle(
                       topLeadingRadius: 6, bottomLeadingRadius: 0,
                       bottomTrailingRadius: 0, topTrailingRadius: 6))
      }
      .clipShape(RoundedRectangle(cornerRadius: 6))
      .overlay(
        RoundedRectangle(cornerRadius: 6)
          .stroke(Color.white.opacity(0.15), lineWidth: 1)
      )
      // Hover ring: the plain button style gives no other sign that the
      // cell is clickable.
      .overlay(
        RoundedRectangle(cornerRadius: 6)
          .stroke(Color.accentColor, lineWidth: 2)
          .opacity(isHovered && isEnabled ? 1 : 0)
      )
      .contentShape(RoundedRectangle(cornerRadius: 6))
    }
    .buttonStyle(.plain)
    .disabled(!isEnabled)
    .opacity(isEnabled ? 1.0 : 0.4)
    .onHover { isHovered = $0 }
    .onChange(of: sort) { isHovered = false }
    // Grow the hovered cell slightly; it draws above its neighbours, which
    // it overlaps by a few points. Reduce Motion leaves out the growth and
    // keeps only the hover ring.
    .scaleEffect(isHovered && isEnabled && !reduceMotion ? 1.1 : 1.0)
    .zIndex(isHovered ? 1 : 0)
    .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovered)
  }

  private var slotDateString: String {
    guard let date = entry.modified else { return "" }
    return DateFormatter.stable(pattern: "MM/dd HH:mm").string(from: date)
  }

  private var slotDiskNames: String? {
    entry.diskNames.isEmpty ? nil : entry.diskNames.joined(separator: ", ")
  }
}
