import DesignSystem
import SwiftUI

struct EmojiSearchSettingsView: View {
  @Bindable var settings: AppSettings
  @Binding var connection: EmojiSearchProvider?
  @State private var chatGPT: ChatGPTSettingsModel
  @State private var openAI: EmojiSearchCredentialModel
  @State private var anthropic: EmojiSearchCredentialModel
  @State private var showingCloudInfo = false
  private let onCredentialsChanged: (EmojiSearchProvider) async -> Void
  private let multilingualModel: EmojiMultilingualModelStore?
  private let onRemoveMultilingualModel: () async throws -> Void

  init(
    settings: AppSettings, connection: Binding<EmojiSearchProvider?>,
    onCredentialsChanged: @escaping (EmojiSearchProvider) async -> Void,
    multilingualModel: EmojiMultilingualModelStore? = nil,
    onRemoveMultilingualModel: @escaping () async throws -> Void
  ) {
    self.settings = settings
    self._connection = connection
    self.multilingualModel = multilingualModel
    self.onRemoveMultilingualModel = onRemoveMultilingualModel
    self.onCredentialsChanged = onCredentialsChanged
    _chatGPT = State(initialValue: ChatGPTSettingsModel(settings: settings))
    let credentials = EmojiSearchCredentials.keychain(service: settings.searchCredentialService)
    _openAI = State(initialValue: EmojiSearchCredentialModel(credentials: credentials))
    _anthropic = State(initialValue: EmojiSearchCredentialModel(credentials: credentials))
  }

  var body: some View {
    Form {
      Section("Local") {
        Toggle(EmojiSearchProvider.lexical.sourceName, isOn: $settings.lexicalSearchEnabled)
          .help("Search emoji names, keywords, shortcodes, symbols and saved items.")
        Toggle(EmojiSearchProvider.miniLM.sourceName, isOn: $settings.miniLMSearchEnabled)
          .help("Find related emoji with MiniLM on this Mac.")
        EmojiMultilingualModelSettings(
          model: multilingualModel, enabled: $settings.multilingualSearchEnabled,
          onRemove: onRemoveMultilingualModel)
        Picker("Results", selection: $settings.groupSearchResultsByProvider) {
          Text("Combined").tag(false)
          Text("By source").tag(true)
        }
        .pickerStyle(.segmented)
        .help("Separate sources can show the same emoji more than once.")
      }
      Section {
        ForEach(EmojiSearchProvider.online) { provider in
          providerRow(provider)
        }
        if !settings.onlineProviders.isEmpty {
          Picker("Search speed", selection: $settings.fastCloudSearch) {
            Text("Standard").tag(false)
            Text("Fast").tag(true)
          }
          .pickerStyle(.segmented)
          .help(cloudTiming)
          .accessibilityHint(cloudTiming)
        }
      } header: {
        HStack(spacing: .ds.spacing.xs) {
          Text("Cloud")
          Button("About cloud search", systemImage: "info.circle") {
            showingCloudInfo.toggle()
          }
          .buttonStyle(.plain)
          .labelStyle(.iconOnly)
          .help("Cloud search, privacy and usage")
          .popover(isPresented: $showingCloudInfo) {
            VStack(alignment: .leading, spacing: .ds.spacing.sm) {
              Text(
                "Enabled providers receive your search and language. Selected text stays on this Mac unless you allow sharing."
              )
              Text(cloudTiming)
            }
            .font(.ds.body)
            .frame(width: 280, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.ds.spacing.md)
          }
        }
      }
      if settings.unconfirmedChatGPTSignOut {
        Section {
          Text(
            "Signed out on this Mac. To finish signing out, disconnect Moji Moji in ChatGPT settings."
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
      await openAI.refreshConnection(.luna, settings: settings)
      await anthropic.refreshConnection(.anthropic, settings: settings)
    }
    .task(id: settings.onlineProviders.contains(.chatGPT)) {
      chatGPT.cancel()
      await chatGPT.refresh()
    }
    .onDisappear { chatGPT.cancel() }
    .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { event in
      if (event.object as? NSWindow)?.identifier == MojiMojiSettingsView.windowIdentifier {
        connection = nil
        chatGPT.cancel()
      }
    }
    .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) {
      event in
      if (event.object as? NSWindow)?.identifier == MojiMojiSettingsView.windowIdentifier,
        !chatGPT.isBusy, !chatGPT.isLoadingModels
      {
        Task { await chatGPT.refresh() }
      }
    }
  }

  private let cloudTiming =
    "Fast starts after 120 ms instead of 300 ms. Extra requests can use more credits or increase API costs."

  private func providerRow(_ provider: EmojiSearchProvider) -> some View {
    let enabled = settings.onlineProviders.contains(provider)
    let saved = provider == .chatGPT ? !chatGPT.needsSetup : keyModel(provider).hasSavedKey
    let setup = provider == .chatGPT ? "Sign In…" : "Add Key…"
    return HStack {
      Text(provider.sourceName)
        .help(provider.disclosure)
      Spacer()
      if settings.sharesPrefill(with: provider) {
        Image(systemName: "text.quote")
          .foregroundStyle(Color.ds.textSecondary)
          .help("Selected text and edits can be sent to this provider.")
          .accessibilityLabel("Selected text sharing on")
      }
      Button(saved ? "Manage…" : setup) { connection = provider }
        .accessibilityLabel((saved ? "Manage " : "Set up ") + provider.sourceName)
        .accessibilityHint(provider.disclosure)
      if enabled || saved {
        Toggle(
          provider.sourceName,
          isOn: Binding(
            get: { settings.onlineProviders.contains(provider) },
            set: { active in
              if active {
                settings.onlineProviders.insert(provider)
                if provider == .chatGPT
                  ? chatGPT.sharingConnection == nil : keyModel(provider).connection == nil
                {
                  connection = provider
                }
              } else {
                settings.onlineProviders.remove(provider)
              }
            })
        )
        .labelsHidden()
        .help(provider.disclosure)
      }
    }
    .disabled(provider == .chatGPT ? chatGPT.isDisconnecting : keyModel(provider).isBusy)
  }

  private func connectionSettings(_ provider: EmojiSearchProvider) -> some View {
    VStack(alignment: .leading, spacing: .ds.spacing.md) {
      Text(provider.sourceName).font(.ds.title3.bold())
      if provider == .chatGPT {
        chatGPTSettings
      } else {
        APIKeySettings(
          settings: settings, provider: provider, model: keyModel(provider),
          onCredentialsChanged: onCredentialsChanged
        )
      }
    }
    .frame(width: 380, alignment: .leading)
    .padding(.ds.spacing.lg)
    .onDisappear {
      if provider == .chatGPT { chatGPT.closeConnectionSettings() }
    }
    .alert("ChatGPT search is on", isPresented: $chatGPT.showConfirmation) {
      Button("Got it") {}
    } message: {
      Text("Searches use your ChatGPT plan or credits.")
    }
  }

  @ViewBuilder private var chatGPTSettings: some View {
    let enabled = settings.onlineProviders.contains(.chatGPT)
    if enabled || chatGPT.needsSetup {
      ChatGPTSearchSettings(settings: settings, model: chatGPT)
      if enabled && !chatGPT.addingAccount && !chatGPT.isConnecting {
        PrefillSharingSettings(
          settings: settings, provider: .chatGPT, connection: chatGPT.sharingConnection)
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
      if let message = chatGPT.message { Text(message) }
    }
    HStack {
      if let usage = ChatGPTAuthorization.usageURL {
        Link("Manage usage", destination: usage)
      }
      Spacer()
      if !chatGPT.isConnecting && !chatGPT.addingAccount {
        Button(chatGPT.needsSetup ? "Cancel" : "Done") { connection = nil }
          .keyboardShortcut(chatGPT.needsSetup ? .cancelAction : .defaultAction)
          .disabled(chatGPT.isBusy)
      }
    }
  }

  private func keyModel(_ provider: EmojiSearchProvider) -> EmojiSearchCredentialModel {
    provider == .luna ? openAI : anthropic
  }

}

private extension EmojiSearchCredentialModel {
  func refreshConnection(_ provider: EmojiSearchProvider, settings: AppSettings) async {
    await refresh(provider: provider)
    guard !Task.isCancelled, !isBusy else { return }
    settings.verifyPrefill(for: provider, connection: connection)
  }
}

private struct PrefillSharingSettings: View {
  let settings: AppSettings
  let provider: EmojiSearchProvider
  let connection: EmojiSearchConnection?
  @State private var pending: EmojiSearchConnection?

  var body: some View {
    if connection != nil || settings.sharesPrefill(with: provider) {
      Toggle(
        isOn: Binding(
          get: { settings.sharesPrefill(with: provider) },
          set: { enabled in
            if enabled {
              pending = connection
            } else {
              settings.revokePrefill(for: provider)
            }
          })
      ) {
        Text("Share selected text and edits")
          .frame(maxWidth: .infinity, alignment: .leading)
      }
      .toggleStyle(.switch)
      .help(
        "When off, searches started with a selection stay private from this provider, even after editing."
      )
      .confirmationDialog(
        "Share selected text with \(provider.sourceName)?",
        isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
        titleVisibility: .visible, presenting: pending
      ) { requested in
        Button("Allow Sharing") {
          if requested == connection { settings.grantPrefill(to: requested) }
        }
        Button("Cancel", role: .cancel) {}
      } message: { _ in
        Text("Opening the picker can send your selection before you type. Edits are shared too.")
      }
    }
  }
}

private struct APIKeySettings: View {
  let settings: AppSettings
  let provider: EmojiSearchProvider
  let model: EmojiSearchCredentialModel
  let onCredentialsChanged: (EmojiSearchProvider) async -> Void
  @Environment(\.dismiss) private var dismiss
  @State private var key = ""
  @State private var replacing = false
  @FocusState private var keyFocused: Bool

  private var editing: Bool { replacing || !model.hasSavedKey }

  var body: some View {
    VStack(alignment: .leading, spacing: .ds.spacing.md) {
      if editing {
        Text(provider.disclosure)
          .fixedSize(horizontal: false, vertical: true)
        SecureField(replacing ? "New API key" : "API key", text: $key)
          .textContentType(.password)
          .focused($keyFocused)
          .onDisappear { keyFocused = false }
          .help("Stored in Keychain on this Mac.")
          .onSubmit(save)
      }
      if let message = model.message, model.hasError {
        Label(message, systemImage: "exclamationmark.triangle")
          .foregroundStyle(Color.ds.danger)
      }
      if !editing && settings.onlineProviders.contains(provider) {
        PrefillSharingSettings(
          settings: settings, provider: provider,
          connection: model.isBusy ? nil : model.connection)
      }
      HStack {
        if editing {
          Spacer()
          Button("Cancel") {
            key = ""
            if replacing {
              replacing = false
            } else {
              dismiss()
            }
          }
          .keyboardShortcut(.cancelAction)
          Button(replacing ? "Save Key" : "Save & Enable", action: save)
            .keyboardShortcut(.defaultAction)
            .disabled(key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        } else {
          Button("Remove Key", role: .destructive, action: remove)
          Spacer()
          Button("Replace Key…") { replacing = true }
          Button("Done") { dismiss() }
            .keyboardShortcut(.defaultAction)
        }
      }
    }
    .disabled(model.isBusy)
    .task(id: replacing) {
      if !replacing { await model.refreshConnection(provider, settings: settings) }
      await Task.yield()
      if !Task.isCancelled && editing { keyFocused = true }
    }
    .onDisappear { key = "" }
    .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { event in
      if (event.object as? NSWindow)?.identifier == MojiMojiSettingsView.windowIdentifier {
        key = ""
      }
    }
  }

  private func remove() {
    guard !model.isBusy else { return }
    settings.credentialsWillChange(for: provider)
    Task {
      if await model.remove(provider: provider) {
        settings.onlineProviders.remove(provider)
        await onCredentialsChanged(provider)
        dismiss()
      }
    }
  }

  private func save() {
    let draft = key.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !model.isBusy, !draft.isEmpty else { return }
    if EmojiSearchCredentials.accepts(draft, for: provider) {
      settings.credentialsWillChange(for: provider)
    }
    let activate = !replacing
    Task {
      if await model.save(draft, provider: provider) {
        key = ""
        replacing = false
        if activate { settings.onlineProviders.insert(provider) }
        await onCredentialsChanged(provider)
      }
    }
  }
}
