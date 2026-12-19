import AppKit
import SwiftUI

struct NativeEmojiSearchField: NSViewRepresentable {
  @Binding var text: String
  let onFocusSearch: () -> Void
  let onKeyDown: (NSEvent, NSTextView) -> Bool

  func makeCoordinator() -> Coordinator {
    Coordinator(parent: self)
  }

  func makeNSView(context: Context) -> NSSearchField {
    let field = NSSearchField()
    field.cell = EmojiSearchFieldCell(textCell: "")
    field.font = .systemFont(ofSize: EmojiPickerMetrics.searchFontSize)
    field.controlSize = .large
    field.drawsBackground = false
    field.backgroundColor = .clear
    field.placeholderString = String(localized: .emSearchPlaceholder)
    field.setAccessibilityLabel(String(localized: .emSearchPlaceholder))
    field.toolTip = "Search up to \(EmojiSearchQuery.maximumCharacters) characters."
    field.maximumRecents = 0
    field.sendsSearchStringImmediately = true
    field.sendsWholeSearchString = false
    field.delegate = context.coordinator
    field.target = context.coordinator
    field.action = #selector(Coordinator.searchChanged(_:))
    context.coordinator.installMonitor(for: field)
    return field
  }

  func updateNSView(_ field: NSSearchField, context: Context) {
    context.coordinator.parent = self
    field.controlSize = .large
    if field.stringValue != text, (field.currentEditor() as? NSTextView)?.hasMarkedText() != true {
      field.stringValue = text
    }
    field.focusRingType = .default
  }

  func sizeThatFits(
    _ proposal: ProposedViewSize, nsView: NSSearchField, context: Context
  ) -> CGSize? {
    CGSize(width: proposal.width ?? 265, height: EmojiPickerMetrics.searchHeight)
  }

  static func dismantleNSView(_ field: NSSearchField, coordinator: Coordinator) {
    coordinator.stop()
    field.delegate = nil
    field.target = nil
    field.action = nil
  }

  static func focus(in window: NSWindow?) {
    func find(in view: NSView) -> NSSearchField? {
      if let field = view as? NSSearchField { return field }
      return view.subviews.lazy.compactMap { find(in: $0) }.first
    }
    guard let window, let content = window.contentView, let field = find(in: content) else {
      return
    }
    window.makeFirstResponder(field)
  }

  final class Coordinator: NSObject, NSSearchFieldDelegate {
    var parent: NativeEmojiSearchField
    private var monitor: Any?

    init(parent: NativeEmojiSearchField) {
      self.parent = parent
    }

    func installMonitor(for field: NSSearchField) {
      monitor = NSEvent.addLocalMonitorForEvents(
        matching: [.keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown]
      ) { [weak self, weak field] event in
        guard let self, let field, let window = field.window, event.window === window else {
          return event
        }
        if event.type != .keyDown {
          if field.bounds.contains(field.convert(event.locationInWindow, from: nil)) {
            parent.onFocusSearch()
          }
          return event
        }
        guard let editor = field.currentEditor() as? NSTextView,
          window.firstResponder === editor
        else { return event }
        return parent.onKeyDown(event, editor) ? nil : event
      }
    }

    func controlTextDidBeginEditing(_ notification: Notification) {
      parent.onFocusSearch()
    }

    func controlTextDidChange(_ notification: Notification) {
      guard let field = notification.object as? NSSearchField else { return }
      searchChanged(field)
    }

    @objc func searchChanged(_ field: NSSearchField) {
      guard (field.currentEditor() as? NSTextView)?.hasMarkedText() != true else { return }
      let value = EmojiSearchQuery.limited(field.stringValue)
      if value != field.stringValue { field.stringValue = value }
      parent.text = value
    }

    func stop() {
      if let monitor { NSEvent.removeMonitor(monitor) }
      monitor = nil
    }
  }
}

private final class EmojiSearchFieldCell: NSSearchFieldCell {
  private let editor = EmojiSearchFieldEditor()

  override func fieldEditor(for controlView: NSView) -> NSTextView? {
    editor.isFieldEditor = true
    editor.isRichText = false
    return editor
  }
}

private final class EmojiSearchFieldEditor: NSTextView {
  override func insertText(_ insertString: Any, replacementRange: NSRange) {
    let replacement: String
    if let value = insertString as? NSAttributedString {
      replacement = value.string
    } else if let value = insertString as? String {
      replacement = value
    } else {
      return
    }
    let range: NSRange
    if replacementRange.location != NSNotFound {
      range = replacementRange
    } else {
      range = hasMarkedText() ? markedRange() : selectedRange()
    }
    guard let selected = EmojiSearchQuery.editableRange(range, in: string) else {
      return
    }
    let prefix = String(string[..<selected.lowerBound])
    let suffix = String(string[selected.upperBound...])
    let edit = EmojiSearchQuery.edit(previous: string, range: range, replacement: replacement)
    if EmojiSearchQuery.accepts(prefix + suffix) {
      let insertedEnd = edit.text.utf16.count - suffix.utf16.count
      let acceptedRange = NSRange(
        location: prefix.utf16.count, length: max(0, insertedEnd - prefix.utf16.count))
      let accepted = (edit.text as NSString).substring(with: acceptedRange)
      super.insertText(accepted, replacementRange: range)
    } else {
      super
        .insertText(
          edit.text, replacementRange: NSRange(location: 0, length: string.utf16.count))
    }
    setSelectedRange(edit.selection)
  }
}
