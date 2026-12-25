import Foundation
import Observation

@Observable
final class ChatGPTSettingsModel {
  private let settings: AppSettings
  private var plan: ChatGPTPlan { settings.chatGPT }
  private(set) var accounts: [ChatGPTAccount] = []
  private(set) var models: [CloudSearchModel] = []
  private(set) var message: String?
  private(set) var modelLoadIssue: String?
  private(set) var isConnecting = false
  private(set) var isDisconnecting = false
  private(set) var isLoadingModels = false
  private(set) var recovery: ChatGPTPlan.Recovery?
  var needsAuthorization: Bool { needsSetup || recovery == .signIn || recovery == .allowPlan }
  var showConfirmation = false
  var addingAccount = false
  @ObservationIgnored private var authorization: Task<Void, Never>?
  @ObservationIgnored private var modelLoad: Task<Void, Never>?
  @ObservationIgnored private var revision = UUID()
  @ObservationIgnored private var managing = false
  @ObservationIgnored private var pendingPlanUsage: EmojiSearchConnection?

  init(settings: AppSettings) { self.settings = settings }

  var selected: ChatGPTAccount? { accounts.first { $0.id == settings.chatGPTAccountID } }
  var needsSetup: Bool { selected?.permitsInference != true }
  var isBusy: Bool { isConnecting || isDisconnecting }
  var connection: EmojiSearchConnection? {
    guard !addingAccount, !isBusy, !needsAuthorization, let selected else { return nil }
    return EmojiSearchConnection(chatGPTAccount: selected.id)
  }

  func refresh() async {
    guard !isBusy else { return }
    let current = revision
    do {
      let profiles = try await plan.accounts.accounts()
      guard revision == current, !Task.isCancelled else { return }
      accounts = profiles
      if let pendingPlanUsage, pendingPlanUsage != connection { dismissPlanUsage() }
      if settings.onlineProviders.contains(.chatGPT), selected == nil {
        settings.disable(.chatGPT, userInitiated: false)
        settings.selectChatGPTAccount(nil)
      } else if managing {
        loadModels()
      } else if let selected {
        let currentRecovery = await plan.recovery(for: selected.id)
        guard revision == current, !Task.isCancelled else { return }
        recovery = currentRecovery
      } else {
        recovery = nil
      }
    } catch {
      guard revision == current, !Task.isCancelled else { return }
      message = ChatGPTAuthError.keychain.message
    }
  }

  func select(_ id: UUID?) {
    guard !isBusy, id != settings.chatGPTAccountID,
      let account = accounts.first(where: { $0.id == id })
    else { return }
    addingAccount = false
    dismissPlanUsage()
    if !account.permitsInference { settings.disable(.chatGPT, userInitiated: false) }
    settings.selectChatGPTAccount(account.id)
    recovery = nil
    if settings.onlineProviders.contains(.chatGPT) {
      enable(EmojiSearchConnection(chatGPTAccount: account.id))
    }
    loadModels()
  }

  func enable(_ ready: EmojiSearchConnection) {
    guard ready == connection else { return }
    if settings.confirmedPlanUsage {
      settings.enable(ready)
    } else {
      settings.disable(.chatGPT, userInitiated: false)
      pendingPlanUsage = ready
      showConfirmation = true
    }
  }

  func acknowledgePlanUsage() {
    defer { dismissPlanUsage() }
    guard let pendingPlanUsage, pendingPlanUsage == connection else { return }
    settings.confirmedPlanUsage = true
    settings.enable(pendingPlanUsage)
  }

  private func dismissPlanUsage() {
    pendingPlanUsage = nil
    showConfirmation = false
  }

  func cancelAuthorization() {
    cancel()
    if selected?.permitsInference == true { loadModels(reload: false) }
  }

  func openConnectionSettings() {
    managing = true
    if selected != nil { loadModels() }
  }

  func closeConnectionSettings() {
    dismissPlanUsage()
    managing = false
    addingAccount = false
    if isConnecting {
      cancel()
    } else if isLoadingModels {
      modelLoad?.cancel()
      modelLoad = nil
      isLoadingModels = false
    }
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
    modelLoadIssue = nil
    models = []
    recovery = nil
  }

  func connect() {
    let enabled = settings.onlineProviders.contains(.chatGPT)
    guard !isBusy else { return }
    dismissPlanUsage()
    let account = addingAccount ? nil : selected
    let requestConsent =
      account?.isSignedIn == true
      && (account?.permitsInference == false || recovery == .allowPlan)
    cancel()
    if account != nil { settings.credentialsWillChange(for: .chatGPT) }
    isConnecting = true
    let current = revision
    authorization = Task {
      var authorizedConnection: EmojiSearchConnection?
      defer {
        if revision == current {
          isConnecting = false
          authorization = nil
          if let authorizedConnection {
            enable(authorizedConnection)
            if enabled || managing { loadModels() }
          }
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
        await plan.invalidate(authorized.id)
        let profiles = try await plan.accounts.accounts()
        guard revision == current, !Task.isCancelled,
          settings.onlineProviders.contains(.chatGPT) == enabled
        else {
          return
        }
        accounts = profiles
        guard authorized.permitsInference,
          profiles.contains(where: { $0.id == authorized.id && $0.permitsInference })
        else {
          if enabled, authorized.id != settings.chatGPTAccountID {
            message = "Plan access wasn’t granted. Your previous account is still selected."
          } else {
            settings.disable(.chatGPT, userInitiated: false)
            settings.selectChatGPTAccount(authorized.id)
          }
          return
        }
        recovery = nil
        settings.credentialsWillChange(for: .chatGPT)
        settings.selectChatGPTAccount(authorized.id)
        authorizedConnection = EmojiSearchConnection(chatGPTAccount: authorized.id)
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
    dismissPlanUsage()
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
          settings.disable(.chatGPT)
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
    recovery = nil
    message = nil
    modelLoadIssue = nil
    isLoadingModels = false
    guard managing || settings.onlineProviders.contains(.chatGPT), let account = selected,
      account.permitsInference
    else { return }
    isLoadingModels = true
    modelLoad = Task {
      guard !Task.isCancelled, revision == current else { return }
      if resume { await plan.resume(account.id) }
      do {
        let choices = try await plan.models(for: account.id, reload: reload)
        let currentRecovery = await plan.recovery(for: account.id)
        guard revision == current, !Task.isCancelled else { return }
        recovery = currentRecovery
        models = choices
        if let slug = settings.chatGPTModel, let choice = choices.first(where: { $0.id == slug }),
          !choice.speeds.contains(settings.chatGPTSpeed)
        {
          settings.setChatGPTSpeed(.standard, for: choice)
        }
      } catch {
        guard revision == current, !Task.isCancelled else { return }
        let issue = EmojiSearchIssue.from(error)
        recovery = ChatGPTPlan.Recovery(issue: issue.kind)
        modelLoadIssue =
          switch issue.kind {
          case .signIn, .planPermission, .planLimit: nil
          case .planRestricted: "Plan access is unavailable for this account, workspace or region."
          case .planConfiguration, .modelUnavailable: "No compatible models available."
          case .connectionStorage: "Couldn’t read the ChatGPT connection from Keychain."
          case .rateLimited: "Too many requests. Try again later."
          default: "Couldn’t load models."
          }
      }
      isLoadingModels = false
      modelLoad = nil
    }
  }
}
