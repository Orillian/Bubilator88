import Foundation

extension FormatStyle where Self == Date.FormatStyle {
  /// Month, day and time of a save slot, as shown in the save sheet, the
  /// Control menu, the Touch Bar and the widget. Shown to the user only, so
  /// it follows their region's order and clock rather than a fixed pattern.
  static var slotDate: Date.FormatStyle {
    .dateTime.month(.twoDigits).day(.twoDigits).hour().minute()
  }
}
