import DesignSystem
import SwiftUI

struct EmojiSearchSettingsView: View {
  @Bindable var settings: AppSettings
  @State private var chatGPT: ChatGPTSettingsModel
  @State private var openAI: EmojiSearchCredentialModel
  @State private var anthropic: EmojiSearchCredentialModel
  private let onCredentialsChanged: (EmojiSearchProvider) async -> Void
  private let multilingualModel: EmojiMultilingualModelStore?
  private let onRemoveMultilingualModel: () async throws -> Void

  init(
    settings: AppSettings, onCredentialsChanged: @escaping (EmojiSearchProvider) async -> Void,
    multilingualModel: EmojiMultilingualModelStore? = nil,
    onRemoveMultilingualModel: @escaping () async throws -> Void
  ) {
    self.settings = settings
    self.multilingualModel = multilingualModel
    self.onRemoveMultilingualModel = onRemoveMultilingualModel
    self.onCredentialsChanged = onCredentialsChanged
    _chatGPT = State(initialValue: ChatGPTSettingsModel(settings: settings))
    let credentials = EmojiSearchCredentials.keychain(service: settings.searchCredentialService)
    _openAI = State(initialValue: EmojiSearchCredentialModel(credentials: credentials))
    _anthropic = State(initialValue: EmojiSearchCredentialModel(credentials: credentials))
  }

  @State private var connection: EmojiSearchProvider?

  var body: some View {
    Form {
      Section("Local Models") {
        Toggle(EmojiSearchProvider.lexical.title, isOn: $settings.lexicalSearchEnabled)
        Toggle(EmojiSearchProvider.miniLM.title, isOn: $settings.miniLMSearchEnabled)
        HStack {
          EmojiMultilingualModelSettings(
            model: multilingualModel, onRemove: onRemoveMultilingualModel)
          Toggle(EmojiSearchProvider.multilingual.title, isOn: $settings.multilingualSearchEnabled)
            .labelsHidden()
        }
        Toggle(isOn: $settings.groupSearchResultsByProvider) {
          Text("Group local results by source")
          Text("Show each source separately. The same emoji can appear more than once.")
        }
      }
      Section {
        ForEach(EmojiSearchProvider.online) { provider in
          providerRow(provider)
        }
        Toggle(isOn: $settings.fastCloudSearch) {
          Text("Fast mode")
          Text(
            "Shorten the pause from 300 to 120 ms. More searches can use extra credits or increase API costs."
          )
        }
      } header: {
        Text("Cloud Providers")
      } footer: {
        explanation(
          "Each enabled provider receives your search and language and has its own results. Selected text stays on this Mac unless you allow sharing with that provider."
        )
      }
      if settings.unconfirmedChatGPTSignOut {
        Section("ChatGPT Sign-Out") {
          explanation(
            "Signed out on this Mac. Remote sign-out wasn’t confirmed. Disconnect Emoji Match in ChatGPT settings."
          )
          HStack {
            if let url = ChatGPTAuthorization.usageURL {
              Link("Manage usage", destination: url)
            }
            Spacer()
            Button("Dismiss") { settings.unconfirmedChatGPTSignOut = false }
          }
        }
      }
    }
    .formStyle(.grouped)
    .sheet(item: $connection) { provider in
      connectionSettings(provider)
    }
    .task {
      await refreshKey(.luna)
      await refreshKey(.anthropic)
    }
    .task(id: settings.onlineProviders.contains(.chatGPT)) {
      chatGPT.cancel()
      await chatGPT.refresh()
    }
    .onDisappear { chatGPT.cancel() }
    .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { event in
      if (event.object as? NSWindow)?.identifier == EmojiMatchSettingsView.windowIdentifier {
        connection = nil
        chatGPT.cancel()
      }
    }
    .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) {
      event in
      if (event.object as? NSWindow)?.identifier == EmojiMatchSettingsView.windowIdentifier,
        !chatGPT.isBusy, !chatGPT.isLoadingModels
      {
        Task { await chatGPT.refresh() }
      }
    }
  }

  private func providerRow(_ provider: EmojiSearchProvider) -> some View {
    let enabled = settings.onlineProviders.contains(provider)
    let ready =
      provider == .chatGPT ? chatGPT.sharingConnection != nil : keyModel(provider).connection != nil
    let saved = provider == .chatGPT ? !chatGPT.accounts.isEmpty : keyModel(provider).hasSavedKey
    return HStack {
      VStack(alignment: .leading) {
        Text(provider.sourceName)
        explanation(provider.billingDescription)
      }
      Spacer()
      if enabled || saved {
        if settings.sharesPrefill(with: provider) {
          Image(systemName: "text.quote")
            .foregroundStyle(Color.ds.textSecondary)
            .help("Selected text and edits can be sent to this provider.")
            .accessibilityLabel("Selected text sharing on")
        }
        Button(saved ? "Manage…" : "Set Up…") { connection = provider }
          .accessibilityLabel("Configure " + provider.sourceName)
      }
      Toggle(
        provider.sourceName,
        isOn: Binding(
          get: { settings.onlineProviders.contains(provider) },
          set: { active in
            if active {
              settings.onlineProviders.insert(provider)
              if !ready { connection = provider }
            } else {
              settings.onlineProviders.remove(provider)
            }
          })
      )
      .labelsHidden()
    }
    .disabled(provider == .chatGPT ? chatGPT.isDisconnecting : keyModel(provider).isBusy)
  }

  private func connectionSettings(_ provider: EmojiSearchProvider) -> some View {
    let enabled = settings.onlineProviders.contains(provider)
    return VStack(alignment: .leading, spacing: .ds.spacing.md) {
      Text(provider.sourceName).font(.headline)
      Text(provider.billingDescription + ". " + provider.disclosure)
        .foregroundStyle(Color.ds.textSecondary)
        .fixedSize(horizontal: false, vertical: true)
      Divider()
      if provider == .chatGPT {
        if enabled {
          ChatGPTSearchSettings(settings: settings, model: chatGPT)
          if !chatGPT.addingAccount && !chatGPT.isConnecting {
            PrefillSharingSettings(
              settings: settings, provider: provider, connection: chatGPT.sharingConnection)
          }
        } else {
          ForEach(chatGPT.accounts) { profile in
            LabeledContent(profile.label) {
              Button("Remove Account", role: .destructive) {
                chatGPT.disconnect(profile.id, forget: true)
              }
              .disabled(chatGPT.isBusy)
            }
          }
          if let message = chatGPT.message { explanation(message) }
        }
      } else {
        APIKeySettings(
          settings: settings, provider: provider, model: keyModel(provider),
          onCredentialsChanged: onCredentialsChanged
        )
        .task { await refreshKey(provider) }
      }
      HStack {
        Spacer()
        Button("Done") { connection = nil }
          .keyboardShortcut(.defaultAction)
          .disabled(provider == .chatGPT ? chatGPT.isBusy : keyModel(provider).isBusy)
      }
    }
    .frame(width: 420, alignment: .leading)
    .padding(.ds.spacing.lg)
    .onDisappear {
      if provider == .chatGPT { chatGPT.closeConnectionSettings() }
    }
    .alert("You’re using your ChatGPT plan", isPresented: $chatGPT.showConfirmation) {
      Button("Got it") {}
    } message: {
      Text(
        "Eligible searches use your ChatGPT allowance or available credits. Manage usage and limits in ChatGPT settings."
      )
    }
  }

  private func keyModel(_ provider: EmojiSearchProvider) -> EmojiSearchCredentialModel {
    provider == .luna ? openAI : anthropic
  }

  private func refreshKey(_ provider: EmojiSearchProvider) async {
    let model = keyModel(provider)
    await model.refresh(provider: provider)
    guard !Task.isCancelled, !model.isBusy else { return }
    settings.verifyPrefill(for: provider, connection: model.connection)
  }

  private func explanation(_ text: String) -> some View {
    Text(text).font(.ds.caption).foregroundStyle(Color.ds.textSecondary)
      .fixedSize(horizontal: false, vertical: true)
  }
}

private struct PrefillSharingSettings: View {
  let settings: AppSettings
  let provider: EmojiSearchProvider
  let connection: EmojiSearchConnection?

  var body: some View {
    Divider()
    Toggle(
      isOn: Binding(
        get: { settings.sharesPrefill(with: provider) },
        set: { enabled in
          if !enabled {
            settings.revokePrefill(for: provider)
          } else if let connection, connection.provider == provider {
            settings.grantPrefill(to: connection)
          }
        })
    ) {
      Text("Share selected text and edits with " + provider.title)
    }
    .toggleStyle(.switch)
    .disabled(connection == nil && !settings.sharesPrefill(with: provider))
    Text(
      "Opening the picker can send the selection before you type. When off, this provider skips the entire prefilled search, even after clearing or Undo."
    )
    .font(.ds.caption).foregroundStyle(Color.ds.textSecondary)
    .fixedSize(horizontal: false, vertical: true)
  }
}

private struct APIKeySettings: View {
  let settings: AppSettings
  let provider: EmojiSearchProvider
  let model: EmojiSearchCredentialModel
  let onCredentialsChanged: (EmojiSearchProvider) async -> Void
  @State private var key = ""

  var body: some View {
    let selected = settings.onlineProviders.contains(provider)
    Group {
      if selected {
        SecureField(model.hasSavedKey ? "Replace API key" : "API key", text: $key)
          .textContentType(.password)
          .onSubmit(save)
      }
      HStack {
        if selected {
          Button("Save Key", action: save)
            .disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        } else {
          Text(provider.title)
        }
        Spacer()
        if model.hasSavedKey {
          Button("Remove Key", role: .destructive) {
            key = ""
            settings.credentialsWillChange(for: provider)
            Task {
              if await model.remove(provider: provider) { await onCredentialsChanged(provider) }
            }
          }
        }
      }
      if let message = model.message {
        Text(message).font(.ds.caption).foregroundStyle(Color.ds.textSecondary)
      } else if selected && model.hasSavedKey {
        Text("Key saved in Keychain.").font(.ds.caption).foregroundStyle(Color.ds.textSecondary)
      }
    }
    .disabled(model.isBusy)
    .onDisappear { key = "" }
    .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { event in
      if (event.object as? NSWindow)?.identifier == EmojiMatchSettingsView.windowIdentifier {
        key = ""
      }
    }
    if selected {
      PrefillSharingSettings(
        settings: settings, provider: provider,
        connection: key.isEmpty && !model.isBusy ? model.connection : nil)
    }
  }

  private func save() {
    guard !model.isBusy, settings.onlineProviders.contains(provider),
      !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    else { return }
    let draft = key
    if EmojiSearchCredentials.accepts(
      draft.trimmingCharacters(in: .whitespacesAndNewlines), for: provider)
    {
      settings.credentialsWillChange(for: provider)
    }
    Task {
      if await model.save(draft, provider: provider) {
        if key == draft { key = "" }
        await onCredentialsChanged(provider)
      }
    }
  }
}
