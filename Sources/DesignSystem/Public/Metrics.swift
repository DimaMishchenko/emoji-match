import SwiftUI

public struct Spacing: Sendable, Equatable {
  static let shared = Self()

  public let xxs: CGFloat = 4
  public let xs: CGFloat = 8
  public let sm: CGFloat = 12
  public let md: CGFloat = 16
  public let lg: CGFloat = 20
  public let xl: CGFloat = 24
  public let xxl: CGFloat = 32
}

public struct Radius: Sendable, Equatable {
  static let shared = Self()

  public let sm: CGFloat = 8
  public let md: CGFloat = 12
  public let lg: CGFloat = 16
  public let xl: CGFloat = 24
  public let full: CGFloat = 999
}

public struct Stroke: Sendable, Equatable {
  static let shared = Self()

  public let hairline: CGFloat = 0.5
  public let thin: CGFloat = 1
  public let regular: CGFloat = 1.5
  public let thick: CGFloat = 2
}

public struct Elevation: Sendable, Equatable {
  static let shared = Self()

  public let flat: Shadow = .init(color: .clear, radius: .zero, x: .zero, y: .zero)
  public let raised: Shadow = .init(color: .black.opacity(0.08), radius: 8, x: .zero, y: 2)
  public let floating: Shadow = .init(color: .black.opacity(0.14), radius: 16, x: .zero, y: 6)
}

public struct Shadow: Sendable, Equatable {
  public let color: Color
  public let radius: CGFloat
  public let x: CGFloat
  public let y: CGFloat
}

public struct Motion: Sendable, Equatable {
  static let shared = Self()

  public let quick: Double = 0.16
  public let standard: Double = 0.24
  public let emphasis: Double = 0.36
}
