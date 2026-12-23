import DesignSystem
import SwiftUI

struct ChatGPTSearchSettings: View {
  @Bindable var settings: AppSettings
  @Bindable var model: ChatGPTSettingsModel
  @Environment(\.colorScheme) private var colorScheme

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
        Text(authorizationPrompt)
          .fixedSize(horizontal: false, vertical: true)
        HStack {
          Button(action: model.connect) {
            HStack(spacing: .ds.spacing.xs) {
              Image("ChatGPTMark").accessibilityHidden(true)
              Text("Continue with ChatGPT").fontWeight(.medium)
            }
            .foregroundStyle(colorScheme == .dark ? Color.black : Color.white)
            .padding(.horizontal, .ds.spacing.md)
            .padding(.vertical, .ds.spacing.sm)
            .background(colorScheme == .dark ? Color.white : Color.black, in: Capsule())
          }
          .buttonStyle(.plain)
          .help("Sign in with OpenAI. Your connection is saved in Keychain on this Mac.")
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

  private var authorizationPrompt: String {
    if model.addingAccount || model.selected == nil {
      return EmojiSearchProvider.chatGPT.disclosure
    }
    if model.accessIssue == .signIn || model.selected?.isSignedIn == false {
      return "Sign in again to use ChatGPT search."
    }
    return "Allow plan access to search with ChatGPT."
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
    if model.paused {
      Text("Check your ChatGPT usage. Resume when you have credits or your limit resets.")
        .fixedSize(horizontal: false, vertical: true)
      Button("Resume Search") { model.loadModels(resume: true) }
    } else if model.isLoadingModels {
      SearchSettingsProgress(title: "Loading models…")
    } else if model.models.isEmpty {
      CloudModelRetry(message: model.modelLoadIssue ?? "Couldn’t load models.") {
        model.loadModels()
      }
    } else {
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
          Button("Enable Search") {
            if let connection = model.connection { settings.enable(connection) }
          }
        }
      }
    }
  }
}
