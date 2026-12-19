import ApplicationServices

struct RecipientContentPolicy {
  struct InputTraits {
    var role: String?
    var subrole: String?
    var textualContext: String?
    var isWebContent = false
    var isInSearchLandmark = false
    var ownsDialogResultList = false
    var hasMultilineEditableAncestor = false
  }

  enum Assessment {
    case unknown
    case webSearch
    case terminal
    case sourceCode

    var allowsRichContent: Bool { self == .unknown }
  }

  static func assess(bundleIdentifier: String?, input: InputTraits) -> Assessment {
    if input.textualContext == "AXTextualContextSourceCode" { return .sourceCode }
    if bundleIdentifier == "com.apple.Terminal", input.role == kAXTextAreaRole {
      return .terminal
    }
    guard input.isWebContent, !input.hasMultilineEditableAncestor, isSingleLine(input.role)
    else { return .unknown }
    if input.subrole == "AXSearchField" || input.role == "AXSearchField"
      || input.isInSearchLandmark || input.ownsDialogResultList
    {
      return .webSearch
    }
    return .unknown
  }

  static func inputTraits(
    for element: AXUIElement,
    attribute: (AXUIElement, String) -> CFTypeRef? = readAttribute
  ) -> InputTraits {
    var input = InputTraits(
      role: attribute(element, kAXRoleAttribute) as? String,
      textualContext: attribute(element, "AXTextualContext") as? String)
    // Only single-line web fields depend on the enclosing document. Each AX
    // attribute can require a synchronous round trip to the recipient process.
    guard input.textualContext != "AXTextualContextSourceCode", isSingleLine(input.role) else {
      return input
    }
    let lineage = ancestors(including: element, attribute: attribute)
    var roles = [input.role]
    for parent in lineage.dropFirst() {
      let role = attribute(parent, kAXRoleAttribute) as? String
      roles.append(role)
      if role == kAXTextAreaRole {
        input.hasMultilineEditableAncestor = true
        return input
      }
    }
    input.isWebContent =
      roles.contains("AXWebArea")
      || attribute(element, "AXDOMClassList") as? [String] != nil
      || attribute(element, "AXDOMIdentifier") as? String != nil
    guard input.isWebContent else { return input }

    var dialog: AXUIElement?
    for (node, role) in zip(lineage, roles) {
      let subrole = attribute(node, kAXSubroleAttribute) as? String
      if CFEqual(node, element) { input.subrole = subrole }
      if subrole == "AXLandmarkSearch" { input.isInSearchLandmark = true }
      if dialog == nil && isDialog(role: role, subrole: subrole) { dialog = node }
    }
    guard let dialog else { return input }
    input.ownsDialogResultList = ["AXOwns", "AXLinkedUIElements"]
      .contains { name in
        guard let values = attribute(element, name) as? [AXUIElement], values.count <= 128 else {
          return false
        }
        return values.contains { related in
          guard attribute(related, kAXRoleAttribute) as? String == kAXListRole else { return false }
          let container = ancestors(including: related, attribute: attribute)
            .first { node in
              isDialog(
                role: attribute(node, kAXRoleAttribute) as? String,
                subrole: attribute(node, kAXSubroleAttribute) as? String)
            }
          return container.map { CFEqual($0, dialog) } == true
        }
      }
    return input
  }

  private static func isSingleLine(_ role: String?) -> Bool {
    role == kAXTextFieldRole || role == kAXComboBoxRole || role == "AXSearchField"
  }

  private static func ancestors(
    including element: AXUIElement, attribute: (AXUIElement, String) -> CFTypeRef?
  ) -> [AXUIElement] {
    var result = [element]
    var current = element
    for _ in 0..<12 {
      guard let raw = attribute(current, kAXParentAttribute),
        CFGetTypeID(raw) == AXUIElementGetTypeID()
      else { break }
      let parent = unsafeBitCast(raw, to: AXUIElement.self)
      guard !result.contains(where: { CFEqual($0, parent) }) else { break }
      result.append(parent)
      current = parent
    }
    return result
  }

  private static func isDialog(role: String?, subrole: String?) -> Bool {
    role == "AXDialog" || subrole == "AXApplicationDialog" || subrole == "AXDialog"
  }

  nonisolated private static func readAttribute(
    _ element: AXUIElement, _ name: String
  ) -> CFTypeRef? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else {
      return nil
    }
    return value
  }
}
