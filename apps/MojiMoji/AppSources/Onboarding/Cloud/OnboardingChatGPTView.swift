import DesignSystem
import SwiftUI

struct OnboardingChatGPTView: View {
  let plan: OnboardingPlan
  let preferred: OnboardingRecommendation
  @Binding var checkpoint: OnboardingCloudCheckpoint
  let onFinish: () -> Void

  private enum Stage: Equatable {
    case setup, compare, checking, notice
    case browser(Recovery)
    case alternative(OnboardingPlan.Choice)
    case failed(String, String, Recovery)
  }

  private enum Recovery {
    case signIn, consent, switchAccount, reload, resume
  }

  @State private var stage = Stage.setup
  @State private var candidate = OnboardingRecommendation.luna
  @State private var accountID: UUID?
  @State private var operation: Task<Void, Never>?
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    OnboardingPage(onBack: back) {
      switch stage {
      case .setup:
        setup
      case .compare:
        comparison
      case .browser(let intent):
        browser(intent: intent)
      case .checking:
        VStack(spacing: .ds.spacing.xl) {
          OnboardingAppIcon(size: 84)
          OnboardingHeading("Connecting ChatGPT…")
          ProgressView().controlSize(.small)
          if case .notice = checkpoint {
            EmptyView()
          } else {
            cancelButton
          }
        }
      case .alternative(let choice):
        VStack(spacing: .ds.spacing.xl) {
          ProviderMark(api: .openAI, size: 54)
          OnboardingHeading(
            "\(preferred.name) isn’t available.",
            subtitle: "\(choice.model.name) is available on this account.")
          Button("Use \(choice.model.name)") {
            start { try await enable(choice) }
          }
          .buttonStyle(OnboardingPrimaryButtonStyle())
          .keyboardShortcut(.defaultAction)
        }
      case .notice:
        notice
      case .failed(let title, let message, let recovery):
        failure(title, message, recovery)
      }
    }
    .overlay(alignment: .topTrailing) {
      if case .setup = stage { CloudPrivacyButton() }
    }
    .animation(reduceMotion ? nil : .easeInOut(duration: .ds.motion.standard), value: stage)
    .onAppear(perform: restore)
    .onDisappear { operation?.cancel() }
  }

  private var back: (() -> Void)? {
    switch stage {
    case .setup:
      return { checkpoint = .intro }
    case .compare, .failed, .alternative:
      return {
        checkpoint = .chatGPT(preferred)
        stage = .setup
      }
    case .notice, .browser, .checking:
      return nil
    }
  }

  private var setup: some View {
    VStack(spacing: .ds.spacing.md) {
      OnboardingHeading("Use your ChatGPT plan.")
      Button {
        candidate = preferred
        stage = .compare
      } label: {
        VStack(spacing: .ds.spacing.xxs) {
          HStack(spacing: 6) {
            Text(preferred.name)
            Image(systemName: "chevron.down").font(.ds.caption.bold())
          }
          .fontWeight(.semibold)
          .padding(.horizontal, .ds.spacing.md)
          .frame(height: 32)
          .onboardingCard(cornerRadius: 16)
          Text(preferred.weeklyExample)
            .font(.system(size: 56, weight: .bold, design: .rounded))
            .tracking(-1.6)
          HStack(spacing: 5) {
            Text("Estimated share of a sample Plus week")
            Image(systemName: "info.circle").foregroundStyle(Color.ds.link)
          }
          Text("1,000 requests a month")
            .font(.system(size: 14))
            .foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
      }
      .buttonStyle(.plain)
      .help("Compare Luna and Sol. These examples depend on your plan and search terms.")
      .accessibilityHint("Compare Luna and Sol")
      ChatGPTContinueButton(minimumWidth: 316) { signIn() }
        .font(.system(size: 16))
        .keyboardShortcut(.defaultAction)
      HStack(spacing: .ds.spacing.sm) {
        Rectangle().frame(height: 1)
        Text("or").foregroundStyle(.primary)
        Rectangle().frame(height: 1)
      }
      .foregroundStyle(.quaternary)
      .frame(width: 306)
      apiButtons
    }
  }

  private var apiButtons: some View {
    HStack(spacing: .ds.spacing.sm) {
      ForEach(OnboardingAPI.allCases, id: \.self) { api in
        Button {
          checkpoint = .api(api, from: preferred)
        } label: {
          HStack(spacing: 10) {
            ProviderMark(api: api, size: 26)
            VStack(alignment: .leading, spacing: 3) {
              Text(api.name).fontWeight(.semibold)
              Text("API key").font(.ds.body).foregroundStyle(.secondary)
            }
            .frame(width: 80, alignment: .leading)
            Image(systemName: "chevron.right")
              .font(.ds.caption.bold())
              .foregroundStyle(.secondary)
          }
          .frame(width: 169, height: 69)
          .onboardingCard()
          .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Use an \(api.name) API key")
      }
    }
  }

  private var comparison: some View {
    VStack(spacing: .ds.spacing.xl) {
      OnboardingHeading(
        "Estimated weekly usage", subtitle: "1,000 requests a month on ChatGPT Plus")
      VStack(spacing: 0) {
        ForEach(OnboardingRecommendation.allCases, id: \.self) { model in
          if model != .luna { Divider() }
          Button {
            candidate = model
          } label: {
            HStack(spacing: .ds.spacing.sm) {
              Image(systemName: model == candidate ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 21))
                .foregroundStyle(model == candidate ? Color.ds.success : .secondary.opacity(0.5))
              VStack(alignment: .leading, spacing: .ds.spacing.xxs) {
                Text(model.name).fontWeight(.semibold)
                Text(model == .luna ? "Lower usage" : "Better matches")
                  .font(.ds.body)
                  .foregroundStyle(.secondary)
              }
              Spacer()
              Text(model.weeklyExample)
                .font(.system(size: 19, weight: .semibold))
                .monospacedDigit()
            }
            .frame(height: 74)
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .accessibilityAddTraits(candidate == model ? .isSelected : [])
        }
      }
      .padding(.horizontal, .ds.spacing.lg)
      .frame(width: 370)
      .onboardingCard()
      Text("Example based on our search tests. Actual usage varies.")
        .font(.system(size: 14))
        .foregroundStyle(.secondary)
      Button("Use \(candidate.name)") {
        checkpoint = .chatGPT(candidate)
        stage = .setup
      }
      .buttonStyle(OnboardingPrimaryButtonStyle())
      .keyboardShortcut(.defaultAction)
    }
  }

  private func browser(intent: Recovery) -> some View {
    VStack(spacing: .ds.spacing.xl) {
      VStack(spacing: .ds.spacing.sm) {
        Label("ChatGPT", systemImage: "lock.fill")
          .font(.ds.caption.bold())
          .foregroundStyle(.secondary)
        Divider()
        HStack(spacing: .ds.spacing.lg) {
          ProviderMark(api: .openAI, size: 41)
          ProgressView().controlSize(.small)
          OnboardingAppIcon(size: 56)
        }
        .padding(.bottom, .ds.spacing.md)
      }
      .padding(.top, .ds.spacing.sm)
      .frame(width: 249)
      .onboardingCard()
      .accessibilityHidden(true)
      OnboardingHeading("Finish in your browser.", subtitle: "Waiting for ChatGPT…")
      HStack(spacing: .ds.spacing.lg) {
        Button("Reopen browser") { signIn(intent) }
          .buttonStyle(.link)
        cancelButton
      }
    }
  }

  private var cancelButton: some View {
    Button("Cancel") {
      operation?.cancel()
      checkpoint = .chatGPT(preferred)
      stage = .failed("Sign-in cancelled.", "Cloud search is still off.", .signIn)
    }
    .buttonStyle(OnboardingSecondaryButtonStyle())
    .keyboardShortcut(.cancelAction)
  }

  private var notice: some View {
    VStack(spacing: .ds.spacing.xl) {
      ProviderMark(api: .openAI, size: 54)
      OnboardingHeading(
        "You’re using your\nChatGPT plan.",
        subtitle: "Cloud searches count toward your plan. You can set a limit in ChatGPT settings."
      )
      .frame(width: 359)
      HStack(spacing: .ds.spacing.md) {
        if let url = ChatGPTAuthorization.usageURL {
          Link("Manage usage", destination: url)
        }
        Button("Got it") {
          resumeNotice(acknowledgingUsage: true)
        }
        .buttonStyle(OnboardingPrimaryButtonStyle())
        .keyboardShortcut(.defaultAction)
      }
    }
  }

  private func failure(_ title: String, _ detail: String, _ recovery: Recovery) -> some View {
    VStack(spacing: .ds.spacing.xl) {
      ProviderMark(api: .openAI, size: 48)
      OnboardingHeading(title, subtitle: detail)
      if recovery == .resume, let url = ChatGPTAuthorization.usageURL {
        HStack(spacing: .ds.spacing.md) {
          Button("Try Again") { reload(resume: true) }
            .buttonStyle(OnboardingSecondaryButtonStyle())
          Link("Manage usage", destination: url)
            .buttonStyle(OnboardingPrimaryButtonStyle())
        }
      } else {
        apiButtons
        Button(recovery == .switchAccount ? "Switch account" : "Try again") {
          if recovery == .reload {
            reload()
          } else {
            signIn(recovery)
          }
        }
        .buttonStyle(OnboardingPrimaryButtonStyle())
      }
    }
  }

  private func restore() {
    switch checkpoint {
    case .intro, .api, .chatGPT: break
    case .review(let id, _):
      accountID = id
      reload()
    case .notice:
      resumeNotice()
    }
  }

  private func resumeNotice(acknowledgingUsage: Bool = false) {
    guard case .notice(let id, let model) = checkpoint else { return }
    accountID = id
    stage = .checking
    start {
      let activation = try await plan.resumeNotice(
        for: id, model: model, acknowledgingUsage: acknowledgingUsage)
      complete(activation)
    }
  }

  private func signIn(_ intent: Recovery = .signIn) {
    checkpoint = .chatGPT(preferred)
    stage = .browser(intent)
    start {
      let grant = try await plan.signIn(
        previous: accountID, switchAccount: intent == .switchAccount,
        requestConsent: intent == .consent)
      accountID = grant.id
      guard grant.permitsInference else { throw EmojiSearchIssue(.planPermission) }
      try await checkModels(grant.id)
    }
  }

  private func reload(resume: Bool = false) {
    guard let accountID else { return }
    start { try await checkModels(accountID, resume: resume) }
  }

  private func checkModels(_ id: UUID, resume: Bool = false) async throws {
    stage = .checking
    guard let choice = try await plan.recommendation(for: id, preferred: preferred, resume: resume)
    else {
      checkpoint = .review(account: id, preferred: preferred)
      stage = .failed(
        "No recommended model available.",
        "Use another account or choose a model later in Settings.",
        .switchAccount)
      return
    }
    if choice.recommendation == preferred {
      try await enable(choice)
    } else {
      checkpoint = .review(account: id, preferred: preferred)
      stage = .alternative(choice)
    }
  }

  private func enable(_ choice: OnboardingPlan.Choice) async throws {
    stage = .checking
    let activation = try await plan.choose(choice)
    checkpoint = .notice(account: choice.accountID, model: choice.recommendation)
    complete(activation)
  }

  private func complete(_ activation: OnboardingPlan.Activation) {
    switch activation {
    case .enabled: onFinish()
    case .needsNotice: stage = .notice
    }
  }

  private func start(_ perform: @escaping () async throws -> Void) {
    operation?.cancel()
    operation = Task {
      do {
        try Task.checkCancellation()
        try await perform()
      } catch {
        guard !Task.isCancelled else { return }
        show(error)
      }
    }
  }

  private func show(_ error: Error) {
    if let auth = error as? ChatGPTAuthError {
      switch auth {
      case .declined:
        stage = .failed("ChatGPT wasn’t connected.", "Cloud search is still off.", .signIn)
      case .invalidClient, .changedAccount:
        stage = .failed("Choose another account.", auth.message, .switchAccount)
      case .keychain:
        stage = .failed("Unlock your Keychain.", auth.message, .signIn)
      default:
        stage = .failed("Sign-in didn’t finish.", auth.message, .signIn)
      }
      return
    }
    let issue = EmojiSearchIssue.from(error)
    switch issue.kind {
    case .planPermission:
      stage = .failed("Plan access is off.", "Cloud search is still off.", .consent)
    case .planRestricted:
      stage = .failed(
        "Plan access unavailable.", "Check your plan or workspace permissions.", .switchAccount)
    case .planLimit:
      stage = .failed("ChatGPT search is paused.", ChatGPTAuthorization.usageGuidance, .resume)
    case .signIn:
      stage = .failed("Sign in again.", "Your ChatGPT session ended.", .signIn)
    case .modelUnavailable, .planConfiguration:
      stage = .failed("No models available.", "Check your account or reload its models.", .reload)
    default:
      let detail =
        switch issue.kind {
        case .rateLimited: "Too many requests. Try again later."
        case .offline: "Try again when you’re online."
        case .timedOut: "The connection timed out. Try again."
        case .connectionStorage: "Unlock your Keychain and try again."
        default: "Try again in a moment."
        }
      if case .checking = stage {
        stage = .failed("Couldn’t load models.", detail, .reload)
      } else {
        stage = .failed("Sign-in didn’t finish.", detail, .signIn)
      }
    }
  }
}
