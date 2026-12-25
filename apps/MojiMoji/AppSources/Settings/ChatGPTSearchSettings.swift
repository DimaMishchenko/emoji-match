import DesignSystem
import SwiftUI

struct ChatGPTSearchSettings: View {
  @Bindable var settings: AppSettings
  @Bindable var model: ChatGPTSettingsModel

  var body: some View {
    if !model.accounts.isEmpty && !model.addingAccount { accountControls }
    if model.isConnecting {
      HStack {
        SearchSettingsProgress(title: "Finish in your browser")
        Spacer()
        Button("Cancel") { model.cancelAuthorization() }
          .keyboardShortcut(.cancelAction)
      }
    } else if model.isDisconnecting {
      SearchSettingsProgress(title: "Signing out…")
    } else {
      if !model.needsAuthorization && !model.addingAccount {
        modelControls
      } else if model.addingAccount || model.accounts.isEmpty || model.selected != nil {
        if let authorizationPrompt {
          Text(authorizationPrompt)
            .fixedSize(horizontal: false, vertical: true)
        }
        Text(EmojiSearchProvider.chatGPT.disclosure)
          .fixedSize(horizontal: false, vertical: true)
        HStack {
          ChatGPTContinueButton(action: model.connect)
          if model.addingAccount {
            Button("Cancel") { model.addingAccount = false }
              .keyboardShortcut(.cancelAction)
          }
        }
      }
    }
    if let message = model.message {
      Label(message, systemImage: "exclamationmark.triangle")
        .fixedSize(horizontal: false, vertical: true)
    }
  }

  private var authorizationPrompt: String? {
    guard !model.addingAccount, model.selected != nil else { return nil }
    if model.recovery == .signIn || model.selected?.isSignedIn == false {
      return "Sign in again to use ChatGPT search."
    }
    return "Allow Moji Moji to use your ChatGPT plan for search."
  }

  private var accountControls: some View {
    CloudSettingMenu(title: "Account", value: model.selected?.label ?? "Choose…") {
      ForEach(model.accounts) { profile in
        Toggle(
          profile.label + (profile.isSignedIn ? "" : " (signed out)"),
          isOn: Binding(
            get: { profile.id == model.selected?.id },
            set: { if $0 { model.select(profile.id) } }))
      }
      Divider()
      Button("Add Account…") { model.addingAccount = true }
      if let selected = model.selected {
        if selected.isSignedIn {
          Button("Sign Out") { model.disconnect(selected.id, forget: false) }
        }
        Button("Remove Account", role: .destructive) {
          model.disconnect(selected.id, forget: true)
        }
      }
    }
    .disabled(model.isBusy)
  }

  private var selectedModel: CloudSearchModel? {
    guard let id = settings.chatGPTModel else {
      return CloudSearchModel.preferred(in: model.models)
    }
    return model.models.first { $0.id == id }
  }

  @ViewBuilder private var modelControls: some View {
    if model.recovery == .reviewUsage {
      Text(ChatGPTAuthorization.usageGuidance)
        .fixedSize(horizontal: false, vertical: true)
      HStack {
        if let url = ChatGPTAuthorization.usageURL {
          Link("Manage usage", destination: url)
            .buttonStyle(.borderedProminent)
            .tint(Color.ds.primary)
        }
        Button("Retry on Next Search") { model.loadModels(resume: true) }
      }
    } else if model.isLoadingModels {
      SearchSettingsProgress(title: "Loading models…")
    } else if model.models.isEmpty {
      CloudModelRetry(message: model.modelLoadIssue ?? "Couldn’t load models.") {
        model.loadModels()
      }
    } else {
      if model.recovery == .retryPending {
        Text("Your next search will check ChatGPT access.")
          .fixedSize(horizontal: false, vertical: true)
      }
      CloudModelPicker(
        models: model.models,
        selected: selectedModel,
        select: { settings.chatGPTModel = $0.id },
        refresh: { model.loadModels() })
      if let selected = selectedModel {
        if settings.onlineProviders.contains(.chatGPT) {
          CloudResponseSpeedPicker(
            provider: .chatGPT, model: selected,
            speed: Binding(
              get: { settings.chatGPTSpeed },
              set: { settings.setChatGPTSpeed($0, for: selected) }))
        } else {
          Text(EmojiSearchProvider.chatGPT.disclosure)
            .fixedSize(horizontal: false, vertical: true)
          Button("Enable Search") {
            if let connection = model.connection { model.enable(connection) }
          }
        }
      }
    }
  }
}

struct ChatGPTContinueButton: View {
  var minimumWidth: CGFloat?
  let action: () -> Void
  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    Button(action: action) {
      HStack(spacing: .ds.spacing.xs) {
        Image("ChatGPTMark").accessibilityHidden(true)
        Text("Continue with ChatGPT").fontWeight(.medium)
      }
      .foregroundStyle(colorScheme == .dark ? Color.black : Color.white)
      .padding(.horizontal, .ds.spacing.md)
      .padding(.vertical, .ds.spacing.sm)
      .frame(minWidth: minimumWidth)
      .background(colorScheme == .dark ? Color.white : Color.black, in: Capsule())
      .contentShape(Capsule())
    }
    .buttonStyle(.plain)
    .help("Sign in with OpenAI. Your connection is saved in Keychain on this Mac.")
    .accessibilityHint(EmojiSearchProvider.chatGPT.disclosure)
  }
}
