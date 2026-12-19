import AppKit
import ApplicationServices

struct TextAnchorLocator {
  private enum Constants {
    static let maximumDescendantDepth = 4
    static let maximumCandidateCount = 64
  }

  private let elements: any AccessibilityElementReading

  init(elements: any AccessibilityElementReading = AccessibilityElementReader()) {
    self.elements = elements
  }

  func anchorRect() -> CGRect? {
    guard let focus = elements.focusedElement() else { return nil }
    return anchorRect(startingFrom: focus)
  }
}

extension TextAnchorLocator {
  func anchorRect(startingFrom focusedElement: AXUIElement) -> CGRect? {
    guard !elements.isWindowElement(focusedElement),
      let input = TextInputFocusLocator(elements: elements).resolve(focusedElement)
    else { return nil }

    let inputRect = usableRect(for: input)
    guard !elements.isSecure(input) else { return inputRect }
    func fitsInput(_ rect: CGRect) -> Bool {
      FocusedTextAnchorHeuristics.isPlausibleTextBounds(
        rect, selectionRange: nil, elementRect: inputRect)
    }

    // Most native editors have a usable range on the focused element itself.
    // Avoid reading its entire accessibility subtree just to return that range.
    var selections: [Selection] = []
    if let exact = exactAnchor(
      for: input, rect: inputRect, selections: &selections), fitsInput(exact)
    {
      return exact
    }
    for child in candidateDescendants(of: input) where !elements.isSecure(child) {
      if let exact = exactAnchor(
        for: child, rect: usableRect(for: child), selections: &selections), fitsInput(exact)
      {
        return exact
      }
    }

    let positions = selections.map(position)
    for position in positions {
      if let bounds = adjacentCharacterRect(position), fitsInput(bounds) { return bounds }
    }
    for position in positions {
      if let bounds = lineRangeCaretRect(position), fitsInput(bounds) { return bounds }
    }
    for position in positions {
      if let bounds = estimatedCaretRect(position), fitsInput(bounds) { return bounds }
    }
    return inputRect
  }
}

private extension TextAnchorLocator {
  struct Selection {
    let element: AXUIElement
    let rect: CGRect?
    let range: CFRange
    let textLength: Int?
    let insertionIndex: Int
  }

  struct Position {
    let selection: Selection
    let line: Int?
    let lineRange: CFRange?
    let column: Int?
  }

  func usableRect(for element: AXUIElement) -> CGRect? {
    guard let rect = elements.elementRect(for: element),
      FocusedTextAnchorHeuristics.isUsableRect(rect)
    else { return nil }
    return rect
  }

  func exactAnchor(
    for element: AXUIElement, rect: CGRect?, selections: inout [Selection]
  ) -> CGRect? {
    var selection: CFRange?
    if let range = elements.selectedTextRange(for: element),
      FocusedTextAnchorHeuristics.isValidRange(range)
    {
      let count = elements.characterCount(of: element)
      if let index = FocusedTextAnchorHeuristics.insertionIndex(in: count, for: range) {
        selection = range
        selections.append(
          Selection(
            element: element, rect: rect, range: range, textLength: count, insertionIndex: index))
      }
    }
    if let marker = elements.selectedTextMarkerRange(for: element),
      let bounds = elements.textMarkerSelectionBounds(for: marker, in: element),
      FocusedTextAnchorHeuristics.isPlausibleTextBounds(
        bounds, selectionRange: selection, elementRect: rect)
    {
      return bounds
    }
    guard let selection else { return nil }
    return selectionBounds(for: selection, in: element, elementRect: rect)
  }

  func position(_ selection: Selection) -> Position {
    let element = selection.element
    let index = selection.insertionIndex
    let line = elements.lineNumber(for: index, in: element)
      .flatMap { FocusedTextAnchorHeuristics.isPlausibleInsertionPointLine($0) ? $0 : nil }
    let range = line.flatMap { elements.rangeForLine($0, in: element) }
    let column = range.flatMap {
      FocusedTextAnchorHeuristics.column(at: index, in: $0, textLength: selection.textLength)
    }
    return Position(selection: selection, line: line, lineRange: range, column: column)
  }

  func candidateDescendants(of inputElement: AXUIElement) -> [AXUIElement] {
    var candidates: [AXUIElement] = []
    var queue = [(element: inputElement, depth: 0)]
    var visited = [inputElement]
    var queueIndex = 0

    while queueIndex < queue.count, visited.count < Constants.maximumCandidateCount {
      let current = queue[queueIndex]
      queueIndex += 1
      guard current.depth < Constants.maximumDescendantDepth else {
        continue
      }

      for child in elements.childElements(of: current.element)
      where !visited.contains(where: { CFEqual($0, child) }) {
        visited.append(child)
        queue.append((child, current.depth + 1))
        if isTextInputCandidate(child) {
          candidates.append(child)
        }
        guard visited.count < Constants.maximumCandidateCount else {
          break
        }
      }
    }
    return candidates
  }

  func adjacentCharacterRect(_ position: Position) -> CGRect? {
    let selection = position.selection
    let range = selection.range
    // At a line boundary the previous character may belong to another line.
    // A malformed line range cannot establish which side is safe to use.
    guard range.length == 0, range.location > 0,
      position.lineRange == nil || (position.column ?? 0) > 0
    else { return nil }
    for adjacent in FocusedTextAnchorHeuristics.candidateCharacterRanges(for: range)
    where FocusedTextAnchorHeuristics.isValidRange(adjacent, textLength: selection.textLength) {
      if let line = position.lineRange,
        adjacent.location >= line.location + line.length
      {
        continue
      }
      guard let value = rangeValue(for: adjacent),
        let bounds = elements.boundsForRangeValue(value, in: selection.element),
        FocusedTextAnchorHeuristics.isPlausibleTextBounds(
          bounds, selectionRange: nil, elementRect: selection.rect)
      else { continue }
      return CGRect(
        x: adjacent.location < range.location ? bounds.maxX : bounds.minX,
        y: bounds.minY, width: 1, height: bounds.height)
    }
    return nil
  }

  func lineRangeCaretRect(_ position: Position) -> CGRect? {
    let selection = position.selection
    guard selection.range.length == 0, position.column == 0, let range = position.lineRange,
      let value = rangeValue(for: range),
      let bounds = elements.boundsForRangeValue(value, in: selection.element),
      FocusedTextAnchorHeuristics.isPlausibleTextBounds(
        bounds, selectionRange: nil, elementRect: selection.rect)
    else { return nil }
    return CGRect(x: bounds.minX, y: bounds.minY, width: 1, height: bounds.height)
  }

  func estimatedCaretRect(_ position: Position) -> CGRect? {
    let selection = position.selection
    let element = selection.element
    guard let elementRect = selection.rect else { return nil }
    let singleLine = isSingleLineTextElement(element)
    let lineHeight = min(FocusedTextAnchorHeuristics.defaultEstimatedLineHeight, elementRect.height)
    let y: CGFloat
    if singleLine {
      y = elementRect.midY - lineHeight / 2
    } else {
      let lineIndex: Int
      if let line = position.line, position.column != nil {
        lineIndex = line
      } else if let line = elements.insertionPointLine(of: element),
        FocusedTextAnchorHeuristics.isPlausibleInsertionPointLine(line)
      {
        lineIndex = max(line - 1, 0)
      } else {
        lineIndex = 0
      }
      y = min(
        elementRect.minY + FocusedTextAnchorHeuristics.estimatedTextVerticalInset
          + CGFloat(lineIndex) * lineHeight,
        elementRect.maxY - lineHeight)
    }

    let minX = min(
      elementRect.minX + leadingTextInset(for: element, in: elementRect),
      max(elementRect.minX, elementRect.maxX - 1))
    let maxX = max(
      minX, elementRect.maxX - FocusedTextAnchorHeuristics.estimatedTextHorizontalInset)
    let column = position.column ?? (singleLine ? selection.insertionIndex : 0)
    let x = min(
      minX + CGFloat(column) * FocusedTextAnchorHeuristics.defaultEstimatedCharacterWidth, maxX)
    return CGRect(x: x, y: y, width: 1, height: lineHeight)
  }

  func selectionBounds(
    for selectedTextRange: CFRange,
    in element: AXUIElement,
    elementRect: CGRect?
  ) -> CGRect? {
    var range = selectedTextRange
    guard let rangeValue = AXValueCreate(.cfRange, &range),
      let bounds = elements.boundsForRangeValue(rangeValue, in: element)
    else {
      return nil
    }

    guard
      FocusedTextAnchorHeuristics.isPlausibleTextBounds(
        bounds, selectionRange: selectedTextRange, elementRect: elementRect)
    else {
      return nil
    }

    return bounds
  }

  func leadingTextInset(for element: AXUIElement, in elementRect: CGRect) -> CGFloat {
    let baseInset =
      elements.role(of: element) == "AXSearchField"
      ? FocusedTextAnchorHeuristics.estimatedSearchFieldHorizontalInset
      : FocusedTextAnchorHeuristics.estimatedTextHorizontalInset

    guard let accessory = leadingAccessoryBounds(in: element, elementRect: elementRect) else {
      return baseInset
    }
    let spacing: CGFloat =
      accessory.height >= elementRect.height
      ? 0 : FocusedTextAnchorHeuristics.estimatedAccessoryTextSpacing
    return FocusedTextAnchorHeuristics.horizontalInset(
      baseInset: baseInset,
      elementMinX: elementRect.minX,
      leadingAccessoryTrailingEdge: accessory.maxX,
      accessorySpacing: spacing
    )
  }

  func leadingAccessoryBounds(in element: AXUIElement, elementRect: CGRect) -> CGRect? {
    let leadingLimit =
      elementRect.minX + FocusedTextAnchorHeuristics.maximumEstimatedAccessoryTextInset
    var candidates = elements.childElements(of: element)
    if let parent = elements.ancestorElements(of: element, maxDepth: 1).first,
      let parentRect = elements.elementRect(for: parent),
      abs(parentRect.minX - elementRect.minX) <= 2,
      abs(parentRect.minY - elementRect.minY) <= 2,
      abs(parentRect.width - elementRect.width) <= 2,
      abs(parentRect.height - elementRect.height) <= 2
    {
      candidates += elements.childElements(of: parent)
        .filter { sibling in
          guard let rect = elements.elementRect(for: sibling),
            abs(rect.minX - elementRect.minX) <= 2,
            abs(rect.minY - elementRect.minY) <= 2,
            abs(rect.height - elementRect.height) <= 2
          else { return false }
          return isLeadingAccessory(sibling)
        }
    }
    return
      candidates.compactMap { child -> CGRect? in
        guard !CFEqual(child, element), isLeadingAccessory(child),
          let rect = elements.elementRect(for: child),
          FocusedTextAnchorHeuristics.isUsableRect(rect),
          rect.minX >= elementRect.minX,
          rect.maxX <= leadingLimit,
          rect.minY >= elementRect.minY,
          rect.maxY <= elementRect.maxY
        else { return nil }
        return rect
      }
      .max { $0.maxX < $1.maxX }
  }

  func isLeadingAccessory(_ element: AXUIElement) -> Bool {
    let role = elements.role(of: element)
    if role == kAXButtonRole || role == kAXImageRole { return true }
    guard role == kAXGroupRole, let rect = elements.elementRect(for: element) else { return false }
    return elements.childElements(of: element)
      .contains { child in
        let childRole = elements.role(of: child)
        return (childRole == kAXButtonRole || childRole == kAXImageRole)
          && elements.elementRect(for: child) == rect
      }
  }

  func rangeValue(for range: CFRange) -> AXValue? {
    var mutableRange = range
    return AXValueCreate(.cfRange, &mutableRange)
  }
}

private extension TextAnchorLocator {
  func isTextInputCandidate(_ element: AXUIElement) -> Bool {
    TextInputFocusLocator(elements: elements).isTextInputCandidate(element)
  }

  func isSingleLineTextElement(_ element: AXUIElement) -> Bool {
    elements.isSingleLineTextRole(elements.role(of: element))
  }
}
