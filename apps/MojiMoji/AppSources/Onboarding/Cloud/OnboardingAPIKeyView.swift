import DesignSystem
import SwiftUI

struct OnboardingAPIKeyView: View {
  let settings: AppSettings
  let api: OnboardingAPI
  let services: EmojiSearchServices
  let onBack: () -> Void
  let onFinish: () -> Void

  private enum Detail { case tutorial, credits }
  private enum Operation { case load, enableSaved, save }
  @State private var model: EmojiSearchCredentialModel
  @State private var detail: Detail?
  @State private var operation: Operation? = .load
  @State private var draft = ""
  @State private var preferredModel: CloudSearchModel
  @State private var draftModel: CloudSearchModel?
  @State private var choosingSavedModel = false
  @State private var replacing = false
  @State private var ready = false
  @State private var message: String?
  @FocusState private var focused: Bool
  @Environment(\.openURL) private var openURL

  init(
    settings: AppSettings, api: OnboardingAPI,
    services: EmojiSearchServices,
    onBack: @escaping () -> Void, onFinish: @escaping () -> Void
  ) {
    self.settings = settings
    self.api = api
    self.services = services
    self.onBack = onBack
    self.onFinish = onFinish
    _preferredModel = State(initialValue: api.defaultModel)
    _model = State(
      initialValue: EmojiSearchCredentialModel(
        credentials: .keychain(service: settings.searchCredentialService),
        gate: services.apiGate(for: api.provider), validate: services.validate))
  }

  private var usingSavedKey: Bool { model.hasSavedKey && !replacing }

  var body: some View {
    ZStack {
      if ready {
        OnboardingPage {
          VStack(spacing: .ds.spacing.xl) {
            Image(systemName: "checkmark.circle.fill")
              .foregroundStyle(Color.ds.success)
              .font(.system(size: 66))
            OnboardingHeading(
              "\(api.name) is on.", subtitle: "Your key is stored in this Mac’s Keychain.")
            Button("Continue", action: onFinish)
              .buttonStyle(OnboardingPrimaryButtonStyle())
              .keyboardShortcut(.defaultAction)
          }
        }
      } else if model.readFailed {
        OnboardingPage(onBack: onBack) {
          VStack(spacing: .ds.spacing.xl) {
            ProviderMark(api: api, size: 48)
            OnboardingHeading(
              "Couldn’t read your saved key.", subtitle: "Unlock your Keychain and try again.")
            if operation == nil {
              Button("Try again") { operation = .load }
                .buttonStyle(OnboardingPrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
            } else {
              ProgressView()
            }
          }
        }
      } else if let detail {
        OnboardingPage(onBack: { self.detail = nil }) {
          switch detail {
          case .tutorial: tutorial
          case .credits: credits
          }
        }
      } else {
        OnboardingPage(onBack: operation == nil || model.isValidating ? onBack : nil) { entry }
          .overlay(alignment: .topTrailing) { CloudPrivacyButton(api: api) }
      }
    }
    .task(id: operation) {
      if let operation { await perform(operation) }
    }
    .onChange(of: draft) {
      draftModel = nil
      model.clearDraftModels()
      message = nil
    }
    .onDisappear { draft = "" }
  }

  private var subtitle: String? {
    if !model.draftModels.isEmpty {
      if let draftModel { return api.estimate(for: draftModel, speed: .standard) }
      return "Choose a model this key can use."
    }
    if usingSavedKey, let connection = model.connection {
      guard let current = settings.apiModel(for: connection) else {
        return "Choose an available model."
      }
      return api.estimate(for: current, speed: settings.apiSpeed(for: connection))
    }
    return nil
  }

  private var entry: some View {
    VStack(spacing: .ds.spacing.sm) {
      ProviderMark(api: api, size: 36)
      OnboardingHeading("\(api.name) API key", subtitle: subtitle)
      keyField
      if !model.draftModels.isEmpty {
        CloudModelPicker(
          models: model.draftModels, selected: draftModel,
          select: {
            draftModel = $0
            message = nil
          }, choosingForSetup: true
        )
        .frame(width: 396)
        .disabled(operation != nil)
      } else if !usingSavedKey {
        recommendations
          .disabled(operation != nil)
      } else if let connection = model.connection,
        model.blocked == .insufficientPermission || settings.apiModel(for: connection) == nil
      {
        if choosingSavedModel {
          APIModelSettings(
            settings: settings, services: services, connection: connection, credentials: model
          )
          .frame(width: 396)
        } else {
          Button("Choose another model") { choosingSavedModel = true }
        }
      }
      if let message {
        HStack(spacing: .ds.spacing.sm) {
          Text(message)
            .foregroundStyle(Color.ds.danger)
            .fixedSize(horizontal: false, vertical: true)
          if (usingSavedKey ? model.blocked : model.validationIssue)?.requiresBillingReview == true,
            let url = api.billingURL
          {
            Link("Manage billing", destination: url)
          }
        }
        .font(.ds.body)
      }
      HStack(spacing: .ds.spacing.md) {
        Button("How to create a key") { detail = .tutorial }
        Divider().frame(height: 14)
        Button("You may have free API credits") { detail = .credits }
          .accessibilityHint("See eligible plans and how to claim credits.")
      }
      .buttonStyle(.link)
      .font(.ds.body.weight(.medium))
      .frame(minHeight: 32)
      .disabled(operation != nil)
      Button(resuming ? "Resume \(api.name)" : "Enable \(api.name)", action: submit)
        .buttonStyle(OnboardingPrimaryButtonStyle())
        .disabled(!canSubmit)
        .keyboardShortcut(.defaultAction)
        .help(api.provider.disclosure)
        .accessibilityHint(api.provider.disclosure)
    }
  }

  private var recommendations: some View {
    VStack(spacing: .ds.spacing.xs) {
      HStack {
        Text("Recommended")
        Spacer()
        Text("Per 1,000 requests")
      }
      .font(.ds.body.weight(.medium))
      .foregroundStyle(.secondary)
      .padding(.horizontal, .ds.spacing.md)
      VStack(spacing: 0) {
        ForEach(api.recommendations) { option in
          let selected = option.id == preferredModel.id
          if option.id != api.defaultModel.id { Divider() }
          Button {
            guard !selected else { return }
            preferredModel = option.model
            if model.validationIssue == .modelUnavailable
              || model.validationIssue == .insufficientPermission
            {
              message = nil
              model.clearDraftModels()
            }
          } label: {
            HStack(spacing: .ds.spacing.sm) {
              Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 19))
                .foregroundStyle(selected ? Color.ds.success : .secondary.opacity(0.5))
                .accessibilityHidden(true)
              Text(option.model.name)
                .fontWeight(.semibold)
                .frame(minWidth: 136, alignment: .leading)
              if let label = option.model.recommendation {
                Text(label).font(.ds.body).foregroundStyle(.secondary)
              }
              Spacer()
              Text("≈\(option.price)").fontWeight(.semibold).monospacedDigit()
                .accessibilityHidden(true)
            }
            .frame(height: 44)
            .contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .accessibilityValue("About \(option.price) per 1,000 requests")
          .accessibilityAddTraits(selected ? .isSelected : [])
        }
      }
      .padding(.horizontal, .ds.spacing.md)
      .onboardingCard()
    }
    .frame(width: 396)
  }

  private var keyField: some View {
    HStack(spacing: .ds.spacing.sm) {
      Image(systemName: "key").foregroundStyle(.secondary)
      if let operation {
        ProgressView().controlSize(.small)
        if model.isValidating {
          Text("Checking key…")
        } else {
          Text(operation == .save ? "Saving in Keychain…" : "Checking Keychain…")
        }
        Spacer()
      } else if usingSavedKey {
        Text(model.requiresNewKey ? "Replace the saved key" : "Saved in Keychain")
        Spacer()
        Button("Replace") {
          replacing = true
          choosingSavedModel = false
          message = nil
        }
      } else {
        SecureField("API key", text: $draft)
          .textFieldStyle(.plain)
          .focused($focused)
          .help("Checked with the provider before saving in Keychain on this Mac.")
          .onSubmit(submit)
          .onAppear { focused = true }
        Button(draft.isEmpty ? "Paste" : "Replace") {
          guard let text = NSPasteboard.general.string(forType: .string), !text.isEmpty else {
            message = "Copy your API key first."
            return
          }
          draft = text.trimmingCharacters(in: .whitespacesAndNewlines)
          focused = true
        }
      }
    }
    .multilineTextAlignment(.leading)
    .controlSize(.large)
    .padding(.horizontal, .ds.spacing.md)
    .frame(width: 396, height: 60)
    .onboardingCard()
    .padding(.top, .ds.spacing.xs)
  }

  private var resuming: Bool {
    usingSavedKey && model.blocked?.requiresBillingReview == true
  }

  private var canSubmit: Bool {
    guard operation == nil, !model.isBusy, !model.readFailed else { return false }
    if usingSavedKey {
      guard let connection = model.connection, settings.apiModel(for: connection) != nil
      else { return false }
      return model.blocked == nil || resuming
    }
    return !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
      && (model.draftModels.isEmpty || draftModel != nil)
  }

  private func submit() {
    guard canSubmit else { return }
    message = nil
    operation = usingSavedKey ? .enableSaved : .save
  }

  private func perform(_ action: Operation) async {
    if action == .load {
      let authorized = await model.refreshConnection(api.provider, settings: settings)
      guard !Task.isCancelled else { return }
      operation = nil
      if authorized, canSubmit, !resuming { onFinish() }
      if let issue = model.blocked, issue.requiresBillingReview {
        message = EmojiSearchCredentialModel.validationMessage(for: api.provider, issue: issue)
      }
      return
    }
    let selection = model.draftModels.isEmpty ? preferredModel : draftModel
    let enabled = await model.enableInOnboarding(
      api, newKey: action == .save ? draft : nil, model: action == .save ? selection : nil,
      settings: settings,
      resumeBilling: resuming)
    guard !Task.isCancelled else { return }
    operation = nil
    guard enabled else {
      message = model.message
      if action == .save, model.validationIssue == .modelUnavailable, let selection {
        message = "\(selection.name) isn’t available. Choose another model or key."
      }
      if action == .enableSaved, message == nil {
        message = "Your saved key changed. Confirm it again."
      }
      return
    }
    draft = ""
    ready = true
  }

  private var tutorial: some View {
    VStack(spacing: .ds.spacing.xl) {
      OnboardingHeading("Create an \(api.name) key.")
      VStack(spacing: 0) {
        if api == .openAI {
          instruction(1, "Create a new secret key.", "Choose your project. Name the key Moji Moji.")
          Divider()
          instruction(
            2, "Choose Restricted.",
            "Allow Write for Responses and token counting. Read access to Models is optional.")
        } else {
          instruction(1, "Create a personal key.", "Choose yourself under Linked account.")
          Divider()
          instruction(
            2, "Choose one workspace.",
            "Moji Moji uses Messages, token counts and model lists. No admin key needed.")
        }
        Divider()
        instruction(3, "Copy the key.", "Paste it in Moji Moji.")
      }
      .padding(.horizontal, .ds.spacing.md)
      .frame(width: 452)
      .onboardingCard()
      if let url = api.keysURL {
        Button(api == .openAI ? "Open API keys" : "Open Claude Console") {
          detail = nil
          openURL(url)
        }
        .buttonStyle(OnboardingPrimaryButtonStyle())
        .keyboardShortcut(.defaultAction)
      }
    }
  }

  private func instruction(_ number: Int, _ title: String, _ detail: String) -> some View {
    HStack(spacing: .ds.spacing.sm) {
      Text("\(number)")
        .fontWeight(.semibold)
        .frame(width: 32, height: 32)
        .background(.quaternary, in: Circle())
      VStack(alignment: .leading, spacing: .ds.spacing.xxs) {
        Text(title).fontWeight(.semibold)
        Text(detail).font(.system(size: 14)).foregroundStyle(.secondary)
      }
      .multilineTextAlignment(.leading)
      .fixedSize(horizontal: false, vertical: true)
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(.vertical, 14)
    .accessibilityElement(children: .combine)
  }

  private var credits: some View {
    VStack(spacing: .ds.spacing.xxl) {
      OnboardingHeading("You may already\nhave API credits.")
      VStack(spacing: .ds.spacing.xs) {
        HStack {
          Text("Plan")
          Spacer()
          Text("Monthly credits")
        }
        .font(.ds.body.weight(.medium))
        .foregroundStyle(.secondary)
        .padding(.horizontal, .ds.spacing.md)
        VStack(spacing: 0) {
          if api == .openAI {
            allowance("ChatGPT Pro", "$100, $200 or $500")
          } else {
            allowance("Claude Max", "$100")
            Divider()
            allowance("Claude Ultra", "$200")
          }
        }
        .padding(.horizontal, .ds.spacing.md)
        .onboardingCard()
      }
      .frame(width: 374)
      if let url = api.creditsURL {
        Link("How to claim credits", destination: url)
          .buttonStyle(OnboardingPrimaryButtonStyle())
          .keyboardShortcut(.defaultAction)
      }
    }
  }

  private func allowance(_ plan: String, _ amount: String) -> some View {
    HStack {
      Text(plan)
      Spacer()
      Text(amount).monospacedDigit()
    }
    .fontWeight(.semibold)
    .frame(height: 61)
    .accessibilityElement(children: .combine)
  }
}
