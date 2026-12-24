import SwiftUI

public struct Typography: Sendable {
  static let shared = Self()

  public let largeTitle: Font = .largeTitle
  public let title: Font = .title
  public let title2: Font = .title2
  public let title3: Font = .title3
  public let headline: Font = .headline
  public let body: Font = .body
  public let callout: Font = .callout
  public let subheadline: Font = .subheadline
  public let footnote: Font = .footnote
  public let caption: Font = .caption
  public let caption2: Font = .caption2
}
