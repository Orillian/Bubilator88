import AppKit
import SwiftUI

/// The system search field: a magnifying glass on the left and a clear
/// button that appears once something is typed.
///
/// SwiftUI's `.searchable` places its field in the window toolbar, which a
/// sheet does not have, so this wraps `NSSearchField` for use inline.
struct SearchField: NSViewRepresentable {
  @Binding var text: String
  var placeholder: String
  /// Takes keyboard focus as soon as the field is in a window.
  var focusOnAppear = false
  /// Called for Escape when the field is already empty. Escape with text
  /// clears it, as in any search field.
  var onEscapeWhenEmpty: (() -> Void)?

  func makeNSView(context: Context) -> NSSearchField {
    let field = FocusingSearchField()
    field.focusOnAppear = focusOnAppear
    field.placeholderString = placeholder
    field.stringValue = text
    field.sendsSearchStringImmediately = true
    field.delegate = context.coordinator
    // The clear button sends the action without a text-change notification.
    field.target = context.coordinator
    field.action = #selector(Coordinator.searchChanged(_:))
    return field
  }

  func updateNSView(_ field: NSSearchField, context: Context) {
    context.coordinator.parent = self
    if field.stringValue != text { field.stringValue = text }
    field.placeholderString = placeholder
  }

  func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

  final class Coordinator: NSObject, NSSearchFieldDelegate {
    var parent: SearchField

    init(parent: SearchField) { self.parent = parent }

    @objc func searchChanged(_ sender: NSSearchField) {
      parent.text = sender.stringValue
    }

    func controlTextDidChange(_ notification: Notification) {
      guard let field = notification.object as? NSSearchField else { return }
      parent.text = field.stringValue
    }

    func control(_ control: NSControl, textView: NSTextView,
                 doCommandBy commandSelector: Selector) -> Bool {
      guard commandSelector == #selector(NSResponder.cancelOperation(_:)),
            control.stringValue.isEmpty,
            let onEscapeWhenEmpty = parent.onEscapeWhenEmpty else { return false }
      onEscapeWhenEmpty()
      return true
    }
  }

  /// Makes itself first responder once it joins a window, which a
  /// SwiftUI focus binding cannot do for an AppKit view.
  private final class FocusingSearchField: NSSearchField {
    var focusOnAppear = false

    override func viewDidMoveToWindow() {
      super.viewDidMoveToWindow()
      guard focusOnAppear, window != nil else { return }
      focusOnAppear = false
      DispatchQueue.main.async { [weak self] in
        guard let self else { return }
        self.window?.makeFirstResponder(self)
      }
    }
  }
}
