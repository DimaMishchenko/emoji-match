import AppKit
import SwiftUI

struct NativeEmojiSearchField: NSViewRepresentable {
  @Environment(\.mojiMojiPresentation) private var presentation
  @Binding var text: String
  let cloudDisclosure: String?
  let onFocusSearch: () -> Void
  let onKeyDown: (NSEvent, NSTextView) -> Bool

  func makeCoordinator() -> Coordinator {
    Coordinator(parent: self)
  }

  func makeNSView(context: Context) -> NSSearchField {
    let field = EmojiSearchField()
    field.font = .systemFont(ofSize: EmojiPickerMetrics.searchFontSize)
    field.controlSize = .large
    field.drawsBackground = false
    field.backgroundColor = .clear
    field.placeholderString = String(localized: .pickerSearchPlaceholder)
    field.setAccessibilityLabel(String(localized: .pickerSearchPlaceholder))
    field.maximumRecents = 0
    field.sendsSearchStringImmediately = true
    field.sendsWholeSearchString = false
    field.delegate = context.coordinator
    field.target = context.coordinator
    field.action = #selector(Coordinator.searchChanged(_:))
    context.coordinator.installMonitor(for: field)
    presentation?.searchField = field
    return field
  }

  func updateNSView(_ field: NSSearchField, context: Context) {
    context.coordinator.parent = self
    let help = cloudDisclosure ?? "Search up to \(EmojiSearchQuery.maximumCharacters) characters."
    if field.toolTip != help {
      field.toolTip = help
      field.setAccessibilityHelp(help)
    }
    if field.stringValue != text, (field.currentEditor() as? NSTextView)?.hasMarkedText() != true {
      field.stringValue = text
    }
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

  static func restoreFocus(to field: NSSearchField?) {
    DispatchQueue.main.async { [weak field] in
      guard let field = field as? EmojiSearchField, let window = field.window,
        window.isKeyWindow, field.currentEditor() == nil
      else { return }
      window.makeFirstResponder(field)
      if let editor = field.currentEditor() as? NSTextView, let range = field.previousSelection,
        NSMaxRange(range) <= editor.string.utf16.count
      {
        editor.setSelectedRange(range)
      }
    }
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
          } else if let editor = field.currentEditor() as? NSTextView, !editor.hasMarkedText() {
            (field as? EmojiSearchField)?.previousSelection = editor.selectedRange()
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
      if parent.text != value { parent.text = value }
    }

    func stop() {
      if let monitor { NSEvent.removeMonitor(monitor) }
      monitor = nil
    }
  }
}

/// Let NSSearchField configure the cell during initialization. Replacing it
/// afterwards loses the editable, selectable, bezel and field-editor defaults.
private final class EmojiSearchField: NSSearchField {
  var previousSelection: NSRange?
  private var hasDrawn = false

  override func viewWillDraw() {
    super.viewWillDraw()
    if !hasDrawn {
      hasDrawn = true
      PickerPerformance.mark("FirstDraw")
    }
  }

  override class var cellClass: AnyClass? {
    get { EmojiSearchFieldCell.self }
    set {}
  }
}

private final class EmojiSearchFieldCell: NSSearchFieldCell {
  private let editor = EmojiSearchFieldEditor()

  override func fieldEditor(for controlView: NSView) -> NSTextView? {
    editor.isFieldEditor = true
    editor.isRichText = false
    editor.allowsUndo = true
    return editor
  }
}

private final class EmojiSearchFieldEditor: NSTextView {
  // AppKit can paste directly into text storage without calling insertText.
  // Route the plain-text paste through the same range-aware edit as typing;
  // clipping the entire field afterwards would erase the suffix and reset Undo.
  override func readSelection(
    from pasteboard: NSPasteboard, type: NSPasteboard.PasteboardType
  )
    -> Bool
  {
    guard isEditable, let text = pasteboard.string(forType: .string) else { return false }
    breakUndoCoalescing()
    insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0))
    breakUndoCoalescing()
    return true
  }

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
      // A rejected keystroke at capacity must not add an empty undo operation.
      if acceptedRange.length == 0 && range.length == 0 && !hasMarkedText() { return }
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
