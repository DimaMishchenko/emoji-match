import DesignSystem
import SwiftUI

struct ChatGPTSearchSettings: View {
  @Bindable var settings: AppSettings
  @Bindable var model: ChatGPTSettingsModel
  @Environment(\.colorScheme) private var colorScheme

  var body: some View {
    if !model.accounts.isEmpty {
      Picker(
        "ChatGPT account",
        selection: Binding(
          get: { model.selected?.id },
          set: { model.select($0) }
        )
      ) {
        Text("Choose an account").tag(UUID?.none)
        ForEach(model.accounts) { profile in
          Text(profile.label + (profile.isSignedIn ? "" : " (signed out)"))
            .tag(Optional(profile.id))
        }
      }
      .disabled(model.isBusy || model.addingAccount)
    }
    if model.isConnecting {
      HStack {
        ProgressView().controlSize(.small)
        Text("Finish in your browser.")
        Spacer()
        Button("Cancel") { model.cancelAuthorization() }
      }
    } else if model.isDisconnecting {
      ProgressView("Signing out…").controlSize(.small)
    } else {
      if let selected = model.selected, selected.permitsInference, !model.addingAccount {
        modelControls
      }
      if !model.accounts.isEmpty && model.selected == nil && !model.addingAccount {
        Button("Add Account…") { model.addingAccount = true }
      } else if model.addingAccount || model.selected?.permitsInference != true {
        if model.selected?.isSignedIn == true && !model.addingAccount {
          Text("ChatGPT plan usage is off. Continue to review permissions.")
            .font(.ds.caption).foregroundStyle(Color.ds.textSecondary)
        }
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
          if model.addingAccount {
            Button("Cancel") { model.addingAccount = false }
          }
        }
      }
      if !model.addingAccount, let selected = model.selected {
        HStack {
          if selected.isSignedIn {
            Button("Sign Out") { model.disconnect(selected.id, forget: false) }
          }
          Button("Remove Account", role: .destructive) {
            model.disconnect(selected.id, forget: true)
          }
          Spacer()
          Button("Add Account…") { model.addingAccount = true }
        }
      }
    }
    if let message = model.message {
      Text(message).font(.ds.caption).foregroundStyle(Color.ds.textSecondary)
    }
    if let usage = ChatGPTAuthorization.usageURL {
      LabeledContent(
        model.selected?.permitsInference == true ? "Using ChatGPT plan" : "ChatGPT plan and credits"
      ) {
        Link("Manage usage", destination: usage)
      }
    }
  }

  @ViewBuilder private var modelControls: some View {
    if model.isLoadingModels {
      ProgressView("Loading models…").controlSize(.small)
    } else if model.paused {
      Button("Resume After Reviewing Usage") { model.loadModels(resume: true) }
    } else if model.models.isEmpty {
      HStack {
        Button("Reload Models") { model.loadModels() }
        Button("Sign In Again…", action: model.connect)
      }
    } else {
      HStack {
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
        Button("Reload Models", systemImage: "arrow.clockwise") { model.loadModels() }
          .labelStyle(.iconOnly)
          .help("Reload available models")
      }
    }
  }
}
