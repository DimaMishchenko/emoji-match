import Foundation
import Observation

@Observable
final class ChatGPTSettingsModel {
  private let settings: AppSettings
  private var plan: ChatGPTPlan { settings.chatGPT }
  private(set) var accounts: [ChatGPTAccount] = []
  private(set) var models: [ChatGPTModel] = []
  private(set) var message: String?
  private(set) var isConnecting = false
  private(set) var isDisconnecting = false
  private(set) var isLoadingModels = false
  private(set) var paused = false
  private var needsConsent = false
  var showConfirmation = false
  var addingAccount = false
  @ObservationIgnored private var authorization: Task<Void, Never>?
  @ObservationIgnored private var modelLoad: Task<Void, Never>?
  @ObservationIgnored private var revision = UUID()

  init(settings: AppSettings) { self.settings = settings }

  var selected: ChatGPTAccount? { accounts.first { $0.id == settings.chatGPTAccountID } }
  var needsSetup: Bool { !accounts.contains(where: \.permitsInference) }
  var isBusy: Bool { isConnecting || isDisconnecting }
  var sharingConnection: EmojiSearchConnection? {
    guard !addingAccount, !isBusy, let selected, selected.permitsInference else { return nil }
    return EmojiSearchConnection(chatGPTAccount: selected.id)
  }

  func refresh() async {
    guard !isBusy else { return }
    let current = revision
    do {
      let profiles = try await plan.accounts.accounts()
      guard revision == current, !Task.isCancelled else { return }
      accounts = profiles
      if settings.onlineProviders.contains(.chatGPT) { loadModels(reload: false) }
    } catch { message = ChatGPTAuthError.keychain.message }
  }

  func select(_ id: UUID?) {
    guard !isBusy else { return }
    addingAccount = false
    settings.selectChatGPTAccount(id)
    loadModels()
  }

  func cancelAuthorization() {
    cancel()
    if selected?.permitsInference == true { loadModels(reload: false) }
  }

  func closeConnectionSettings() {
    addingAccount = false
    if isConnecting { cancelAuthorization() }
  }

  func cancel() {
    revision = UUID()
    authorization?.cancel()
    authorization = nil
    modelLoad?.cancel()
    modelLoad = nil
    isConnecting = false
    isLoadingModels = false
    addingAccount = false
    message = nil
    models = []
    paused = false
  }

  func connect() {
    let enabled = settings.onlineProviders.contains(.chatGPT)
    guard !isBusy, enabled || needsSetup else { return }
    let account = addingAccount ? nil : selected
    let requestConsent =
      account?.isSignedIn == true && (account?.permitsInference == false || needsConsent)
    cancel()
    if account != nil { settings.credentialsWillChange(for: .chatGPT) }
    isConnecting = true
    let current = revision
    authorization = Task {
      var reloadModels = false
      defer {
        if revision == current {
          isConnecting = false
          authorization = nil
          if reloadModels { loadModels() }
        }
      }
      do {
        try Task.checkCancellation()
        let authorized = try await plan.accounts.signIn(
          id: account?.id,
          requestConsent: requestConsent)
        try Task.checkCancellation()
        guard revision == current, settings.onlineProviders.contains(.chatGPT) == enabled else {
          return
        }
        settings.credentialsWillChange(for: .chatGPT)
        await plan.invalidate(authorized.id)
        let profiles = try await plan.accounts.accounts()
        guard revision == current, !Task.isCancelled,
          settings.onlineProviders.contains(.chatGPT) == enabled
        else {
          return
        }
        accounts = profiles
        settings.selectChatGPTAccount(authorized.id)
        guard authorized.permitsInference else { return }
        if enabled {
          reloadModels = true
        } else {
          settings.onlineProviders.insert(.chatGPT)
        }
        if !settings.confirmedPlanUsage {
          showConfirmation = true
          settings.confirmedPlanUsage = true
        }
      } catch {
        guard revision == current, !Task.isCancelled else { return }
        let profiles = try? await plan.accounts.accounts()
        guard revision == current, !Task.isCancelled else { return }
        if let profiles {
          accounts = profiles
          if !enabled, profiles.count == 1, let profile = profiles.first, !profile.isSignedIn {
            settings.selectChatGPTAccount(profile.id)
          }
        }
        message = (error as? ChatGPTAuthError ?? .unavailable).message
      }
    }
  }

  func disconnect(_ id: UUID, forget: Bool) {
    guard !isBusy else { return }
    cancel()
    isDisconnecting = true
    let removingSelection = settings.chatGPTAccountID == id
    if removingSelection {
      settings.credentialsWillChange(for: .chatGPT)
    }
    Task {
      defer { isDisconnecting = false }
      await plan.invalidate(id)
      do {
        let revoked = try await plan.accounts.disconnect(id: id, forget: forget)
        if removingSelection {
          settings.onlineProviders.remove(.chatGPT)
          if forget { settings.selectChatGPTAccount(nil) }
        }
        if !revoked { settings.unconfirmedChatGPTSignOut = true }
        accounts = try await plan.accounts.accounts()
      } catch {
        message = "Couldn’t remove the connection from Keychain. Try again."
      }
    }
  }

  func loadModels(resume: Bool = false, reload: Bool = true) {
    modelLoad?.cancel()
    let current = UUID()
    revision = current
    models = []
    paused = false
    needsConsent = false
    message = nil
    isLoadingModels = false
    guard settings.onlineProviders.contains(.chatGPT), let account = selected,
      account.permitsInference
    else { return }
    isLoadingModels = true
    modelLoad = Task {
      if resume { await plan.resume(account.id) }
      do {
        let choices = try await plan.models(for: account.id, reload: reload)
        guard revision == current, !Task.isCancelled else { return }
        models = choices
        if let slug = settings.chatGPTModel, !choices.contains(where: { $0.id == slug }) {
          message = "Your previous model isn’t available. Choose another model."
        }
      } catch {
        let limited = await plan.paused(account.id)
        guard revision == current, !Task.isCancelled else { return }
        paused = limited
        needsConsent = (error as? EmojiSearchIssue)?.kind == .planPermission
        message =
          EmojiSearchIssue.from(error, fallbackMessage: "Couldn’t load ChatGPT models.").message
      }
      isLoadingModels = false
      modelLoad = nil
    }
  }
}
