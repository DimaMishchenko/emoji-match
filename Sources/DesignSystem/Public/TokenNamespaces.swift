import SwiftUI

extension Color {
  public static var ds: Colors { Colors.shared }
}

extension Font {
  public static var ds: Typography { Typography.shared }
}

extension CGFloat {
  public struct DesignSystemNamespace {
    public var spacing: Spacing { Spacing.shared }
    public var radius: Radius { Radius.shared }
    public var stroke: Stroke { Stroke.shared }

    public init() {}
  }

  public static var ds: DesignSystemNamespace { .init() }
}

extension Double {
  public struct DesignSystemNamespace {
    public var motion: Motion { Motion.shared }

    public init() {}
  }

  public static var ds: DesignSystemNamespace { .init() }
}

extension Shadow {
  public static var ds: Elevation { Elevation.shared }
}

extension View {
  public func shadow(_ token: Shadow) -> some View {
    shadow(
      color: token.color,
      radius: token.radius,
      x: token.x,
      y: token.y
    )
  }
}
