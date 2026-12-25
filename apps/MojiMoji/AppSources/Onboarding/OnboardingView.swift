import DesignSystem
import SwiftUI

struct OnboardingView: View {
  static let size = CGSize(width: 688, height: 548)
  static let practiceHeaderHeight: CGFloat = 44
  let controller: OnboardingController
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  private var settings: AppSettings { controller.settings }

  var body: some View {
    ZStack {
      OnboardingBackground()
      if controller.wantsWelcome {
        OnboardingWelcomeView(
          motion: controller.motion?.timeline, isVisible: controller.isWindowVisible,
          onSelect: controller.stopMotion, onContinue: controller.begin)
      } else if controller.access != .granted {
        OnboardingPermissionView(controller: controller)
      } else {
        setup
      }
    }
    .font(.system(size: 15))
    .tint(Color.ds.link)
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .ignoresSafeArea()
    .animation(
      reduceMotion ? nil : .easeInOut(duration: .ds.motion.standard),
      value: settings.onboarding.step)
  }

  @ViewBuilder private var setup: some View {
    switch settings.onboarding.step {
    case .welcome:
      EmptyView()
    case .mac:
      OnboardingMacView(controller: controller)
    case .languages:
      OnboardingLanguagesView(controller: controller)
    case .cloud:
      @Bindable var settings = settings
      OnboardingCloudView(
        settings: settings, checkpoint: $settings.onboarding.cloud,
        services: controller.services,
        onBack: { settings.onboarding.step = .mac }, onFinish: controller.startPractice)
    case .practice:
      if controller.isPracticePickerOpen {
        Text("Choose any emoji")
          .font(.system(size: 18, weight: .semibold, design: .rounded))
          .accessibilityAddTraits(.isHeader)
          .frame(height: Self.practiceHeaderHeight)
          .frame(maxHeight: .infinity, alignment: .top)
          .allowsHitTesting(false)
          .transition(.identity)
      } else {
        OnboardingShortcutView(controller: controller)
      }
    case .finished:
      if let emoji = controller.selectedEmoji {
        OnboardingCompletionView(
          emoji: emoji, shortcut: settings.openShortcut,
          showsSelectionTip: settings.prefillSelectedText, departing: controller.motion != nil,
          onDone: controller.done)
      }
    }
  }
}

struct OnboardingPermissionView: View {
  let controller: OnboardingController
  @State private var details = false
  @State private var failedToOpen = false

  private var limited: Bool { controller.access == .limited }
  private var repair: Bool { controller.settings.onboarding.step != .mac }
  private var showsPreview: Bool {
    if #available(macOS 27.3, *) { return !limited }
    return false
  }

  private var back: (() -> Void)? {
    guard !limited, !repair, !controller.requestedAccess else { return nil }
    return controller.showExamples
  }

  private var title: String {
    if limited { return "Full access is required." }
    if repair { return "Restore full access." }
    return controller.requestedAccess ? "Allow access to continue." : "Use Moji Moji in any app."
  }

  private var subtitle: String {
    if limited { return "Only some apps are allowed. We’ll show you how to switch to full access." }
    if showsPreview { return "Full access lets the picker insert emoji at your cursor." }
    if #available(macOS 27, *) {
      return "Turn on Moji Moji in Device Control and Data Access."
    }
    return "Turn on Moji Moji in Accessibility."
  }

  var body: some View {
    OnboardingPage(onBack: back) {
      VStack(spacing: showsPreview ? .ds.spacing.sm : .ds.spacing.xxl) {
        OnboardingHeading(title, subtitle: subtitle)
        if showsPreview {
          OnboardingAccessPreview(isVisible: controller.isWindowVisible && !details)
          VStack(spacing: .ds.spacing.xxs) {
            Text("macOS shows five warnings for one permission.")
              .fontWeight(.semibold)
            Text(
              "Moji Moji doesn’t scan your photos, read your browsing history or log keystrokes."
            )
            .foregroundStyle(.primary.opacity(0.8))
            .frame(maxWidth: 380)
          }
          .fixedSize(horizontal: false, vertical: true)
        } else {
          OnboardingAppIcon(size: 94)
        }
        VStack(spacing: .ds.spacing.sm) {
          Button("Open System Settings") {
            failedToOpen = !controller.openAccessSettings()
          }
          .buttonStyle(OnboardingPrimaryButtonStyle())
          .keyboardShortcut(.defaultAction)
          Button(PermissionExplanation.title) { details = true }
            .buttonStyle(.link)
        }
      }
    }
    .opacity(details ? 0 : 1)
    .disabled(details)
    .accessibilityHidden(details)
    .overlay {
      if details {
        PermissionExplanation(searchesSelection: controller.settings.prefillSelectedText) {
          details = false
        }
      }
    }
    .alert("Couldn’t open System Settings", isPresented: $failedToOpen) {
      Button("OK", role: .cancel) {}
    } message: {
      Text("Open Privacy & Security in System Settings to allow Moji Moji.")
    }
  }
}

private struct OnboardingMacView: View {
  let controller: OnboardingController
  private enum Detail { case permission, privacy, login }
  @State private var detail: Detail?
  private var login: LaunchAtLogin { controller.launchAtLogin }
  private var search: EmojiSearchStore { controller.searchStore }
  private var localSearch: Bool { search.loadError == nil && !search.isPreparing }

  var body: some View {
    Group {
      switch detail {
      case .permission:
        PermissionExplanation(searchesSelection: controller.settings.prefillSelectedText) {
          detail = nil
        }
      case .privacy:
        privacy
      case .login:
        loginDetails
      case nil:
        checklist
      }
    }
    .onAppear { login.refresh() }
  }

  private var checklist: some View {
    OnboardingPage(onBack: controller.showExamples) {
      VStack(spacing: 0) {
        OnboardingAppIcon(size: 82)
        OnboardingHeading("On this Mac")
          .padding(.top, .ds.spacing.xs)
        VStack(spacing: 0) {
          row(permissionName, enabled: true) {
            info("Permission details", .permission)
          }
          Divider()
          row("On-device search", enabled: localSearch) {
            if !localSearch {
              Text(search.isPreparing ? "Preparing…" : "Unavailable")
                .foregroundStyle(.secondary)
            }
            info("On-device privacy", .privacy)
          }
          Divider()
          row("Launch at login", enabled: login.setupSelection) {
            if login.needsApproval || login.errorMessage != nil {
              Button("Review") { detail = .login }
                .buttonStyle(.link)
            } else {
              Toggle(
                "Launch at login",
                isOn: Binding(get: { login.setupSelection }, set: login.setSetupSelection)
              )
              .labelsHidden()
              .toggleStyle(.switch)
            }
          }
        }
        .padding(.horizontal, .ds.spacing.lg)
        .frame(width: 420)
        .onboardingCard(cornerRadius: 20)
        .padding(.top, 28)
        Button("Continue") {
          guard !controller.requireAccess() else { return }
          guard login.enableByDefaultIfNeeded() else { detail = .login; return }
          controller.continueAfterMac()
        }
        .buttonStyle(OnboardingPrimaryButtonStyle())
        .keyboardShortcut(.defaultAction)
        .padding(.top, 38)
      }
    }
  }

  private var permissionName: String {
    if #available(macOS 27.3, *) { return "Full Mac access" }
    return "Accessibility permission"
  }

  private func row<Trailing: View>(
    _ title: String, enabled: Bool, @ViewBuilder trailing: () -> Trailing
  ) -> some View {
    HStack(spacing: .ds.spacing.sm) {
      Image(systemName: enabled ? "checkmark.circle.fill" : "circle")
        .font(.system(size: 21))
        .foregroundStyle(enabled ? Color.ds.success : Color.ds.textSecondary)
        .accessibilityHidden(true)
      Text(title).font(.system(size: 17, weight: .medium))
        .accessibilityValue(enabled ? "On" : "Off")
      Spacer()
      trailing()
    }
    .frame(height: 62)
  }

  private func info(_ label: String, _ destination: Detail) -> some View {
    Button {
      detail = destination
    } label: {
      Image(systemName: "info.circle").font(.system(size: 17))
        .frame(width: 32, height: 32)
        .contentShape(.rect)
    }
    .buttonStyle(.link)
    .accessibilityLabel(label)
    .help(label)
  }

  private var privacy: some View {
    OnboardingPage(onBack: { detail = nil }) {
      VStack(spacing: .ds.spacing.xl) {
        OnboardingAppIcon(size: 78)
        OnboardingHeading("Search on your Mac.")
        VStack(spacing: 0) {
          privacyRow("🔎", "Your searches", "Moji Moji doesn’t save a search history.")
          Divider()
          privacyRow("📋", "The clipboard", "Used for pasting and restored when possible.")
          Divider()
          privacyRow("🔒", "Selected text", "Stays on this Mac until you enable cloud search.")
        }
        .padding(.horizontal, .ds.spacing.lg)
        .frame(width: 440)
        .onboardingCard()
        Button("Got it") { detail = nil }
          .buttonStyle(OnboardingPrimaryButtonStyle())
          .keyboardShortcut(.defaultAction)
      }
    }
  }

  private func privacyRow(_ emoji: String, _ title: String, _ text: String) -> some View {
    HStack(spacing: .ds.spacing.md) {
      Text(emoji).font(.system(size: 27)).accessibilityHidden(true)
      VStack(alignment: .leading, spacing: .ds.spacing.xxs) {
        Text(title).fontWeight(.semibold)
        Text(text).font(.system(size: 14)).foregroundStyle(.secondary)
      }
      Spacer()
    }
    .multilineTextAlignment(.leading)
    .frame(height: 67)
    .accessibilityElement(children: .combine)
  }

  private var loginDetails: some View {
    OnboardingPage(onBack: { detail = nil }) {
      VStack(spacing: .ds.spacing.xxl) {
        OnboardingAppIcon(size: 84)
        OnboardingHeading(
          login.errorMessage ?? "Allow launch at login.",
          subtitle: "You can keep using the picker either way.")
        HStack(spacing: .ds.spacing.sm) {
          Button("Later") { detail = nil }.buttonStyle(OnboardingSecondaryButtonStyle())
          if login.needsApproval || login.canRegister {
            Button(login.needsApproval ? "Open Login Items" : "Try again") {
              if login.needsApproval {
                login.openLoginItems()
              } else {
                login.setEnabled(!login.isEnabled)
              }
              detail = nil
            }
            .buttonStyle(OnboardingPrimaryButtonStyle())
            .keyboardShortcut(.defaultAction)
          }
        }
      }
    }
  }
}
