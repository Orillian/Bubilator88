import Foundation

/// A save state the desktop widget asks for, through `bubilator88://resume`
/// or `bubilator88://load?slot=N`.
///
/// Separate from `LaunchRequest`, whose `boot` URL mounts disks: these name a
/// state file and leave the disks to it.
nonisolated enum StateLoadRequest: Equatable {
  /// The resume file: the state saved at the last quit, or the game left
  /// for a widget request. On a running machine it swaps with what runs.
  case resume
  /// A numbered slot, loaded whether or not the app was already running.
  case slot(Int)

  /// The request `url` names, or nil when it is not one of these hosts and
  /// belongs to `LaunchRequest.parse`.
  ///
  /// - Throws: `StateLoadURLError.badSlot` for a `load` URL without a slot
  ///   number in `1...slotCount`.
  static func parse(_ url: URL, slotCount: Int) throws -> StateLoadRequest? {
    guard url.scheme?.lowercased() == "bubilator88" else { return nil }
    switch url.host?.lowercased() {
    case "resume":
      return .resume
    case "load":
      let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
      guard let value = items.first(where: { $0.name == "slot" })?.value,
            let slot = Int(value), (1...slotCount).contains(slot) else {
        throw StateLoadURLError.badSlot
      }
      return .slot(slot)
    default:
      return nil
    }
  }
}

nonisolated enum StateLoadURLError: LocalizedError {
  case badSlot

  var errorDescription: String? {
    switch self {
    case .badSlot:
      String(localized: "The URL does not name a save slot.",
             comment: "Error: bubilator88://load without a valid slot=N")
    }
  }
}
