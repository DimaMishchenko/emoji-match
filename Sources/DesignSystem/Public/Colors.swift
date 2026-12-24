import Observation
import SwiftUI
import Synchronization

@Observable
public final class Colors: Sendable {
  public static let shared = Colors()

  @ObservationIgnored
  private let primaryStorage: Mutex<PrimaryColors>

  public var primary: Color {
    get {
      access(keyPath: \.primary)
      return primaryStorage.withLock(\.primary)
    }
    set {
      withMutation(keyPath: \.primary) {
        withMutation(keyPath: \.onPrimary) {
          let onPrimary = newValue.dsAccessibleForeground
          primaryStorage.withLock {
            $0.primary = newValue
            $0.onPrimary = onPrimary
          }
        }
      }
    }
  }

  public var onPrimary: Color {
    access(keyPath: \.onPrimary)
    return primaryStorage.withLock(\.onPrimary)
  }

  public let success: Color = .green
  public let warning: Color = .orange
  public let danger: Color = .red
  public let info: Color = .blue
  public let background: Color = .dsSystemBackground
  public let surface: Color = .dsSecondarySystemBackground
  public let surfaceElevated: Color = .dsTertiarySystemBackground
  public let separator: Color = .dsSeparator
  public let overlay: Color = .black.opacity(0.16)
  public let textPrimary: Color = .dsPrimaryText
  public let textSecondary: Color = .dsSecondaryText
  public let textTertiary: Color = .dsTertiaryText
  public let link: Color = .dsLink
  public let disabled: Color = .dsDisabled
  public let placeholder: Color = .dsPlaceholder
  public let raw = RawColors()

  init() {
    let primary = Color.blue
    primaryStorage = Mutex(.init(primary: primary, onPrimary: primary.dsAccessibleForeground))
  }
}

private struct PrimaryColors: Sendable {
  var primary: Color
  var onPrimary: Color
}

public struct RawColors: Sendable {
  public let red: Color = .red
  public let orange: Color = .orange
  public let yellow: Color = .yellow
  public let green: Color = .green
  public let mint: Color = .mint
  public let teal: Color = .teal
  public let cyan: Color = .cyan
  public let blue: Color = .blue
  public let indigo: Color = .indigo
  public let purple: Color = .purple
  public let pink: Color = .pink
  public let brown: Color = .brown
  public let gray: Color = .gray
  public let white: Color = .white
  public let black: Color = .black
}
