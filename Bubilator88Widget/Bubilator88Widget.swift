import AppKit
import SwiftUI
import WidgetKit

/// The game played last, with its screen at quit, and the most recently saved
/// slots: none on the small widget, more as the widget grows.
///
/// Taps go through the app's URL scheme rather than App Intents, which need a
/// signing team the ad-hoc release build does not have.
///
/// View text is resolved here with `String(localized:)`: a `Text` key is
/// resolved later by the widget host, which in testing sometimes fell back
/// to English.
struct ContinueEntry: TimelineEntry {
  let date: Date
  let resume: SaveSlotSummary?
  let slots: [SaveSlotSummary]
}

struct ContinueProvider: TimelineProvider {
  /// Most slots any family shows (the extra-large grid).
  private static let maxSlots = 6

  func placeholder(in context: Context) -> ContinueEntry {
    ContinueEntry(date: .now, resume: nil, slots: [])
  }

  func getSnapshot(in context: Context, completion: @escaping (ContinueEntry) -> Void) {
    completion(entry(for: context.family))
  }

  /// The app reloads the timeline when it quits and when it saves a slot;
  /// the hourly refresh only catches files changed some other way.
  func getTimeline(in context: Context, completion: @escaping (Timeline<ContinueEntry>) -> Void) {
    completion(Timeline(entries: [entry(for: context.family)],
                        policy: .after(.now.addingTimeInterval(60 * 60))))
  }

  private func entry(for family: WidgetFamily) -> ContinueEntry {
    ContinueEntry(date: .now, resume: SaveSlotSummary.resume(),
                  slots: SaveSlotSummary.recentSlots(limit: Self.slotCount(for: family)))
  }

  static func slotCount(for family: WidgetFamily) -> Int {
    switch family {
    case .systemSmall: 0
    case .systemMedium: 2
    case .systemLarge: 3
    default: maxSlots
    }
  }
}

enum WidgetURL {
  static let resume = URL(string: "bubilator88://resume")!

  static func slot(_ slot: Int) -> URL {
    URL(string: "bubilator88://load?slot=\(slot)")!
  }
}

// MARK: - Views

/// A 320×200 thumbnail scaled up without smoothing, in the PC-8801's 16:10.
///
/// When the desktop dims its widgets, the screen is desaturated so it takes
/// the same glass look as the system's widgets rather than staying in color.
/// The default accented mode would flatten it into a single-color silhouette.
struct ScreenImage: View {
  let png: Data?

  var body: some View {
    Group {
      if let png, let image = NSImage(data: png) {
        Image(nsImage: image)
          .resizable()
          .interpolation(.none)
          .widgetAccentedRenderingMode(.desaturated)
      } else {
        Color.black
      }
    }
    .aspectRatio(16 / 10, contentMode: .fit)
    .clipShape(RoundedRectangle(cornerRadius: 6))
  }
}

extension View {
  /// Opens `url` on a click anywhere on this view.
  ///
  /// A `Link` around the view is not enough: on macOS 27.2 a click on an
  /// image inside one, or on a shape drawn over the image inside the label,
  /// falls through to the widget's `widgetURL`; only its text took the link.
  /// A `Link` whose label is just a shape, laid over the view, takes the
  /// whole area.
  func linked(to url: URL) -> some View {
    overlay {
      Link(destination: url) {
        Rectangle().fill(.black.opacity(0.02))
      }
    }
  }
}

/// The game played last: its screen at quit and its name.
struct ResumeView: View {
  let resume: SaveSlotSummary
  var nameFont: Font = .caption

  var body: some View {
    VStack(alignment: .leading, spacing: 4) {
      ScreenImage(png: resume.thumbnail)
      Text(resume.gameName ?? String(localized: "Untitled"))
        .font(nameFont.weight(.semibold))
        .lineLimit(1)
    }
  }
}

/// Shown in place of the last game when there is no resume file.
struct NothingPlayedView: View {
  var body: some View {
    VStack(spacing: 4) {
      Image(systemName: "gamecontroller")
        .font(.title2)
      Text(String(localized: "Nothing played yet"))
        .font(.caption)
        .multilineTextAlignment(.center)
    }
    .foregroundStyle(.secondary)
  }
}

/// One slot: its thumbnail, number, game and save date.
struct SlotTile: View {
  let slot: SaveSlotSummary
  /// Text beside the thumbnail rather than under it.
  var horizontal = false

  var body: some View {
    Group {
      if horizontal {
        HStack(spacing: 6) {
          ScreenImage(png: slot.thumbnail)
          caption
          Spacer(minLength: 0)
        }
      } else {
        VStack(alignment: .leading, spacing: 2) {
          ScreenImage(png: slot.thumbnail)
          caption
        }
      }
    }
    .linked(to: WidgetURL.slot(slot.slot ?? 1))
  }

  private var caption: some View {
    VStack(alignment: .leading, spacing: 0) {
      Text(String(localized: "Slot \(slot.slot ?? 0)"))
        .font(.caption2.weight(.semibold))
      if let name = slot.gameName {
        Text(name)
          .font(.caption2)
          .lineLimit(1)
      }
      Text(slot.date.formatted(.dateTime.month().day().hour().minute()))
        .font(.caption2)
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .minimumScaleFactor(0.8)
    }
  }
}

struct ContinueWidgetView: View {
  @Environment(\.widgetFamily) private var family
  let entry: ContinueEntry

  var body: some View {
    Group {
      if let resume = entry.resume {
        layout(resume)
      } else if family == .systemSmall || entry.slots.isEmpty {
        NothingPlayedView()
      } else {
        // The slots still show when the resume file is gone.
        layout(nil)
      }
    }
    .containerBackground(.fill.tertiary, for: .widget)
    // With nothing to resume, a click only opens the app: `resume` would
    // just report the missing file.
    .widgetURL(entry.resume == nil ? nil : WidgetURL.resume)
  }

  @ViewBuilder
  private func layout(_ resume: SaveSlotSummary?) -> some View {
    switch family {
    case .systemSmall:
      if let resume { ResumeView(resume: resume) }
    case .systemMedium:
      HStack(alignment: .top, spacing: 10) {
        resumeLink(resume)
        slotList { slots in
          VStack(alignment: .leading, spacing: 6) {
            ForEach(slots, id: \.slot) { SlotTile(slot: $0, horizontal: true) }
          }
        }
      }
    case .systemLarge:
      VStack(alignment: .leading, spacing: 10) {
        resumeLink(resume, nameFont: .headline)
        slotList { slots in
          HStack(alignment: .top, spacing: 8) {
            ForEach(slots, id: \.slot) { SlotTile(slot: $0) }
          }
        }
      }
    default:
      HStack(alignment: .top, spacing: 14) {
        resumeLink(resume, nameFont: .headline)
        slotList { slots in
          Grid(alignment: .topLeading, horizontalSpacing: 8, verticalSpacing: 8) {
            ForEach(Array(stride(from: 0, to: slots.count, by: 2)), id: \.self) { row in
              GridRow {
                ForEach(slots[row..<min(row + 2, slots.count)], id: \.slot) { SlotTile(slot: $0) }
              }
            }
          }
        }
      }
    }
  }

  @ViewBuilder
  private func resumeLink(_ resume: SaveSlotSummary?, nameFont: Font = .caption) -> some View {
    if let resume {
      ResumeView(resume: resume, nameFont: nameFont)
        .linked(to: WidgetURL.resume)
    } else {
      NothingPlayedView()
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
  }

  /// The slots in `content`, or a note when none has been saved.
  @ViewBuilder
  private func slotList(@ViewBuilder content: ([SaveSlotSummary]) -> some View) -> some View {
    if entry.slots.isEmpty {
      Text(String(localized: "No save states yet"))
        .font(.caption)
        .foregroundStyle(.secondary)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    } else {
      content(entry.slots)
    }
  }
}

// MARK: - Widget

struct ContinueWidget: Widget {
  var body: some WidgetConfiguration {
    StaticConfiguration(kind: "Continue", provider: ContinueProvider()) { entry in
      ContinueWidgetView(entry: entry)
    }
    .configurationDisplayName(Text("Continue"))
    .description(Text("The game you played last, with your latest save states."))
    .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .systemExtraLarge])
  }
}

@main
struct Bubilator88WidgetBundle: WidgetBundle {
  var body: some Widget {
    ContinueWidget()
  }
}
