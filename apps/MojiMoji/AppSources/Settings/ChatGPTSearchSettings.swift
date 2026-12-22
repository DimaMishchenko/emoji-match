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
        ProgressView().controlSize(.small)
        Text("Finish in your browser")
        Spacer()
        Button("Cancel") { model.cancelAuthorization() }
          .keyboardShortcut(.cancelAction)
      }
    } else if model.isDisconnecting {
      ProgressView("Signing out…").controlSize(.small)
    } else {
      if model.selected?.permitsInference == true && !model.addingAccount {
        modelControls
      } else if model.addingAccount || model.accounts.isEmpty || model.selected != nil {
        Text(
          model.selected?.isSignedIn == true && !model.addingAccount
            ? "Allow plan access to search with ChatGPT." : EmojiSearchProvider.chatGPT.disclosure
        )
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

  private var accountControls: some View {
    HStack {
      Text("Account")
      Spacer()
      Picker(
        "Account",
        selection: Binding(
          get: { model.selected?.id },
          set: { model.select($0) })
      ) {
        Text("Choose…").tag(UUID?.none)
        ForEach(model.accounts) { profile in
          Text(profile.label + (profile.isSignedIn ? "" : " (signed out)"))
            .tag(Optional(profile.id))
        }
      }
      .labelsHidden()
      .frame(maxWidth: 230, alignment: .trailing)
      .lineLimit(1)
      .truncationMode(.middle)
      Menu("Account options", systemImage: "ellipsis.circle") {
        Button("Add Account…") { model.addingAccount = true }
        if let selected = model.selected {
          Divider()
          if selected.isSignedIn {
            Button("Sign Out") { model.disconnect(selected.id, forget: false) }
          }
          Button("Remove Account", role: .destructive) {
            model.disconnect(selected.id, forget: true)
          }
        }
      }
      .labelStyle(.iconOnly)
      .menuIndicator(.hidden)
      .fixedSize()
      .help("Add, sign out or remove an account")
    }
    .disabled(model.isBusy)
  }

  @ViewBuilder private var modelControls: some View {
    if model.isLoadingModels {
      ProgressView("Loading models…").controlSize(.small)
    } else if model.paused {
      Button("Resume Search") { model.loadModels(resume: true) }
    } else if model.models.isEmpty {
      HStack {
        Button("Reload Models") { model.loadModels() }
        Button("Sign In Again…", action: model.connect)
      }
    } else {
      HStack {
        Text("Model")
        Spacer()
        Picker(
          "Model",
          selection: Binding(
            get: { settings.chatGPTModel ?? model.models.first?.id ?? "" },
            set: { settings.chatGPTModel = $0 })
        ) {
          if let slug = settings.chatGPTModel, !model.models.contains(where: { $0.id == slug }) {
            Text("Unavailable").tag(slug)
          }
          ForEach(model.models) { Text($0.name).tag($0.id) }
        }
        .labelsHidden()
        .frame(maxWidth: 230, alignment: .trailing)
        Button("Reload Models", systemImage: "arrow.clockwise") { model.loadModels() }
          .labelStyle(.iconOnly)
          .help("Reload available models")
      }
    }
  }
}
