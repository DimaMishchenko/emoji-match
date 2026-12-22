import AccessibilitySupport
import AppKit
import SwiftUI

nonisolated enum AppIdentity {
  static let bundleID = Bundle.main.bundleIdentifier ?? "com.dimasike.mojimoji"
  static let applicationSupport = URL.applicationSupportDirectory
    .appending(path: bundleID, directoryHint: .isDirectory)
}

@main
struct App: SwiftUI.App {
  @NSApplicationDelegateAdaptor(ClipboardLifecycle.self) private var clipboardLifecycle
  @State private var needsClipboardRecovery = false
  @State private var pendingCopy: EmojiSelection?
  @State private var settings: AppSettings
  private let launchAtLogin = LaunchAtLogin()
  private let shouldConfigureLoginItem: Bool
  @State private var panel: NSPanel?
  @State private var settingsWindow: NSWindow?
  @State private var settingsPage: MojiMojiSettingsView.Page? = .general
  @State private var searchConnection: EmojiSearchProvider?
  @State private var sessionID = UUID()
  @State private var opening: Task<Void, Never>?
  @State private var genmojiCapture: GenmojiCaptureSession?
  private let searchStore = EmojiSearchStore(preparingInBackground: true)
  private let usageStore: EmojiUsageStore
  private let systemShortcutMonitor = SystemShortcutMonitor()
  private let searchServices: EmojiSearchServices
  private let multilingualModel: EmojiMultilingualModelStore?
  #if DEBUG
    @State private var didOpenVerificationWindow = false
    private var verificationLaunch: VerificationLaunch?
    private var verificationAppearance: NSAppearance.Name?

    private enum VerificationLaunch {
      case settings
      case picker(String)
    }
  #endif

  init() {
    #if DEBUG
      let arguments = ProcessInfo.processInfo.arguments
      if let index = arguments.firstIndex(of: "--verification-directory"),
        index + 1 < arguments.count
      {
        let directory = URL(fileURLWithPath: arguments[index + 1]).standardizedFileURL
          .resolvingSymlinksInPath()
        if directory.path.hasPrefix("/private/tmp/moji-moji-")
          || directory.path.hasPrefix("/tmp/moji-moji-")
        {
          PickerPerformance.traceToStandardError = arguments.contains("--verification-timing")
          PickerPerformance.mark("Initialize")
          NativePickerSupport.enabled = !arguments.contains("--verification-no-native")
          if let appearanceIndex = arguments.firstIndex(of: "--verification-appearance"),
            appearanceIndex + 1 < arguments.count
          {
            switch arguments[appearanceIndex + 1] {
            case "light": verificationAppearance = .aqua
            case "dark": verificationAppearance = .darkAqua
            case "dark-contrast": verificationAppearance = .accessibilityHighContrastDarkAqua
            case "light-contrast": verificationAppearance = .accessibilityHighContrastAqua
            default: break
            }
          }
          if arguments.contains("--verification-open-settings") {
            verificationLaunch = .settings
          } else if let queryIndex = arguments.firstIndex(of: "--verification-query"),
            queryIndex + 1 < arguments.count
          {
            verificationLaunch = .picker(arguments[queryIndex + 1])
          }
          let suite = AppIdentity.bundleID + ".verification." + directory.lastPathComponent
          let defaults = UserDefaults(suiteName: suite) ?? .standard
          shouldConfigureLoginItem = false
          _settings = State(
            initialValue: AppSettings(
              defaults: defaults, prefix: "verification.settings",
              credentialService: suite + ".search", credentialDirectory: directory))
          usageStore = EmojiUsageStore(
            defaults: defaults, storageKey: "verification.history",
            libraryDirectory: directory.appendingPathComponent("library"),
            preparesInBackground: true)
          let model = try? EmojiMultilingualModelStore.live(
            applicationSupportRoot: directory.appending(path: "models"))
          multilingualModel = model
          searchServices = Self.makeSearchServices(model: model)
          return
        }
      }
    #endif
    let environment = ProcessInfo.processInfo.environment
    shouldConfigureLoginItem =
      environment["XCTestConfigurationFilePath"] == nil && environment["XCTestBundlePath"] == nil
    _settings = State(initialValue: AppSettings())
    usageStore = EmojiUsageStore(preparesInBackground: true)
    let model = try? EmojiMultilingualModelStore.live(
      applicationSupportRoot: AppIdentity.applicationSupport.appending(path: "Models"))
    multilingualModel = model
    searchServices = Self.makeSearchServices(model: model)
  }

  private static func makeSearchServices(
    model: EmojiMultilingualModelStore?
  ) -> EmojiSearchServices {
    EmojiSearchServices(
      multilingualResourceDirectory: {
        guard let model else { throw EmojiSearchIssue(.modelUnavailable) }
        do {
          return try await model.availableResourceDirectory()
        } catch EmojiMultilingualModelStore.Failure.notInstalled {
          throw EmojiSearchIssue(.modelNotInstalled)
        }
      })
  }

  var body: some Scene {
    MenuBarExtra {
      Button(String(localized: .menuOpen)) { openMojiMoji() }
      if needsClipboardRecovery {
        Button("Retry Clipboard Restore") {
          if !TextPasteController.session.restorePendingClipboard() {
            showError(
              "Couldn’t Restore Clipboard",
              detail: "Retry within one minute. Copying another item cancels recovery.")
          }
        }
      }
      if let pendingCopy {
        Button("Copy Last Selection") {
          copy(pendingCopy); self.pendingCopy = nil
        }
        Button("Discard Last Selection") { self.pendingCopy = nil }
      }
      if let error = settings.registrationError { Text(error) }
      Button("Settings…") { openSettings() }.keyboardShortcut(",")
      Button(String(localized: .menuQuit)) { NSApp.terminate(nil) }.keyboardShortcut("q")
    } label: {
      Label {
        Text(.appName)
      } icon: {
        if needsClipboardRecovery || pendingCopy != nil || settings.registrationError != nil {
          Image(systemName: "exclamationmark.triangle")
        } else {
          Image(.menuBarIcon)
        }
      }
      .accessibilityLabel(Text(.appName))
      .help(Text(.appName))
      .task {
        TextPasteController.session.recoveryChanged = { needsClipboardRecovery = $0 }
        systemShortcutMonitor.onRegistrationChanged = { settings.registrationError = $0 }
        systemShortcutMonitor.shortcut = settings.openShortcut
        systemShortcutMonitor.onShortcutRestored = { settings.openShortcut = $0 }
        systemShortcutMonitor.start { openMojiMoji() }
        PickerPerformance.mark(
          settings.registrationError == nil ? "ShortcutReady" : "ShortcutFailed")
        if shouldConfigureLoginItem { launchAtLogin.applyDefault(in: .standard) }
        #if DEBUG
          if !didOpenVerificationWindow, let verificationLaunch {
            if let verificationAppearance {
              NSApp.appearance = NSAppearance(named: verificationAppearance)
            }
            didOpenVerificationWindow = true
            switch verificationLaunch {
            case .settings: openSettings()
            case .picker(let query): openMojiMoji(queryOverride: query)
            }
          }
        #endif
        await EmojiBrowserCatalog.prepareForBrowsing()
        PickerPerformance.mark("CatalogReady")
        await EmojiGlyph.prepareFirstPage()
      }
      .onChange(of: settings.miniLMSearchEnabled) { _, enabled in
        if !enabled { Task { await searchServices.releaseEnglishResources() } }
      }
      .onChange(of: settings.multilingualSearchEnabled) { _, enabled in
        if !enabled { Task { await searchServices.releaseMultilingualResources() } }
      }
      .onChange(of: settings.openShortcut, initial: true) { _, shortcut in
        systemShortcutMonitor.shortcut = shortcut
      }
    }
    .menuBarExtraStyle(.menu)
  }

  private func openMojiMoji(queryOverride: String? = nil) {
    PickerPerformance.mark("Open")
    opening?.cancel()
    sessionID = UUID()
    let request = sessionID
    let initiatingApp = NSWorkspace.shared.frontmostApplication
    pendingCopy = nil
    if panel != nil { searchServices.endSession() }
    genmojiCapture?.cancel()
    genmojiCapture = nil
    panel?.close()
    panel = nil
    searchStore.clearQuery()
    usageStore.refreshLibrary()
    PickerPerformance.mark("LibraryChecked")
    opening = Task {
      guard !Task.isCancelled, request == sessionID,
        queryOverride != nil || initiatingApp == NSWorkspace.shared.frontmostApplication
      else { return }
      let anchor = queryOverride == nil ? await TextAnchorResolver.anchorRect() : nil
      guard !Task.isCancelled, request == sessionID,
        queryOverride != nil || initiatingApp == NSWorkspace.shared.frontmostApplication
      else { return }
      PickerPerformance.mark(anchor == nil ? "FallbackAnchor" : "Anchor")
      let captured =
        queryOverride == nil && initiatingApp != nil && AccessibilityPermission.isGranted
        ? InsertionDestination.capture(includeSelectedText: settings.prefillSelectedText) : nil
      guard !Task.isCancelled, request == sessionID,
        queryOverride != nil || initiatingApp == NSWorkspace.shared.frontmostApplication,
        captured == nil || captured?.application == initiatingApp
      else { return }
      PickerPerformance.mark("RecipientChecked")
      presentPicker(
        request: request, anchor: anchor, captured: captured, queryOverride: queryOverride)
    }
  }

  private func presentPicker(
    request: UUID, anchor: CGRect?, captured: InsertionDestination?, queryOverride: String?
  ) {
    let size = CGSize(
      width: EmojiPickerMetrics.contentWidth, height: EmojiPickerMetrics.expandedHeight)
    let initialQuery = queryOverride ?? captured?.selectedText ?? ""
    let prefilled = !initialQuery.isEmpty
    let providers = settings.searchProviders(prefilled: prefilled)
    let searchModels = searchServices.models(settings: settings, prefilled: prefilled)
    let panel = MojiMojiPanel(
      contentSize: size,
      onClose: {
        PickerPerformance.mark("Closed")
        for source in searchModels { source.model.invalidate() }
        guard sessionID == request else { return }
        searchServices.endSession()
        searchStore.clearQuery()
        self.panel = nil
      }
    ) { close in
      MojiMojiView(
        contentWidth: size.width,
        searchStore: searchStore,
        usageStore: usageStore,
        onSubmit: { selection in
          guard request == sessionID else { return }
          close(); deliver(selection, to: captured)
        },
        onSelectEmoji: { selection in
          guard request == sessionID else { return }
          close(); deliver(selection, to: captured)
        },
        onCreateGenmoji: NativeGenmoji.isAvailable && captured?.allowsRichContent != false
          ? { prompt in
            guard request == sessionID else { return }
            settingsWindow?.orderOut(nil)
            close()
            createGenmoji(
              prompt: prompt, destination: captured,
              appKitAnchor: anchor.map {
                MojiMojiPanelGeometry.appKitRect(
                  fromTopLeftRect: $0,
                  primaryScreenHeight: NSScreen.screens.first?.frame.maxY ?? 0)
              })
          } : nil,
        onClose: close,
        initialQuery: initialQuery,
        allowsRichContent: captured?.allowsRichContent ?? true,
        defaultSkinTone: settings.defaultSkinTone,
        onCopySelection: copy,
        enabledSearchProviders: providers, configuredCloudProviders: settings.onlineProviders,
        groupSearchResultsByProvider: settings.groupSearchResultsByProvider,
        searchModels: searchModels, multilingualModel: multilingualModel,
        onClearQuery: searchServices.clearQuery,
        onOpenSearchSettings: { openSettings(page: .search, connection: $0) }
      )
    }
    self.panel = panel
    PickerPerformance.mark("PanelBuilt")
    panel.show(anchorRect: anchor)
    PickerPerformance.mark("Shown")
  }

  private func createGenmoji(
    prompt: String, destination: InsertionDestination?, appKitAnchor: CGRect?,
    onFinish: (() -> Void)? = nil
  ) {
    genmojiCapture?.cancel()
    let request = sessionID
    let capture = GenmojiCaptureSession()
    genmojiCapture = capture
    capture.onCapture = { glyph in
      guard sessionID == request else { return }
      genmojiCapture = nil
      do {
        let selection = try usageStore.importAdaptiveGlyph(glyph, asGenmoji: true)
        if let onFinish {
          onFinish()
        } else {
          deliver(selection, to: destination, afterGenmoji: true)
        }
      } catch {
        showError("Couldn’t Save Genmoji", detail: error.localizedDescription)
        onFinish?()
      }
    }
    capture.onCancel = {
      guard sessionID == request else { return }
      genmojiCapture = nil
      _ = destination?.activatedForDelivery(afterGenmoji: true)
      onFinish?()
    }
    capture.onError = { _ in
      guard sessionID == request else { return }
      genmojiCapture = nil
      showError(
        "Couldn’t Open Genmoji",
        detail: "You can import a copied Genmoji in Settings → Genmoji.")
      _ = destination?.activatedForDelivery(afterGenmoji: true)
      onFinish?()
    }
    #if DEBUG
      capture.onDiagnostic = { diagnostic in
        FileHandle.standardError.write(
          Data("Genmoji capture: \(diagnostic.phase.rawValue) \(diagnostic.message)\n".utf8))
      }
    #endif
    capture.start(prompt: prompt, anchorRect: appKitAnchor)
  }

  private func deliver(
    _ selection: EmojiSelection, to destination: InsertionDestination?, afterGenmoji: Bool = false
  ) {
    let request = sessionID
    guard let destination, destination.initialSelectedRange != nil else {
      offerCopy(
        selection,
        detail: AccessibilityPermission.isGranted
          ? "Moji Moji couldn’t verify an editable selection. Copy the item and paste it where you want it."
          : "Automatic insertion requires Accessibility access. You can copy this item without granting access."
      )
      return
    }
    guard selection.asset == nil || destination.allowsRichContent else {
      offerCopy(selection, detail: "This field accepts text only.")
      return
    }
    let session = TextPasteController.session
    let write = session.beginRequest()
    PickerPerformance.mark("Delivery")
    Task {
      if afterGenmoji {
        for _ in 0..<25 {
          guard sessionID == request, session.isPending(write),
            GenmojiCaptureSession.paletteIsFrontmost
          else { break }
          do { try await Task.sleep(for: .milliseconds(20)) } catch { return }
        }
      }
      if sessionID == request, session.isPending(write),
        let destination = destination.activatedForDelivery(afterGenmoji: afterGenmoji)
      {
        PickerPerformance.mark("RecipientActivated")
        let firstFocusTurn = ContinuousClock.now.advanced(by: .milliseconds(20))
        if let delivery = await usageStore.delivery(for: selection),
          sessionID == request, session.isPending(write),
          let payload = await TextPasteController.Payload.prepare(selection, data: delivery.data)
        {
          var deadline = firstFocusTurn
          for _ in 0..<25 {
            do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
            guard sessionID == request else { return }
            guard session.isPending(write), usageStore.contains(delivery) else { break }
            let result = session.paste(
              payload, to: destination, request: write, focusRestored: true,
              isCurrent: { sessionID == request && usageStore.contains(delivery) })
            if result == .dispatched {
              usageStore.record(delivery)
              return
            }
            guard result == .awaitingFocus, session.isPending(write),
              sessionID == request, destination.restoreFocus()
            else { break }
            deadline = .now.advanced(by: .milliseconds(20))
          }
        }
      }
      guard sessionID == request, session.isLatest(write) else { return }
      let foreground = NSWorkspace.shared.frontmostApplication?.processIdentifier
      guard
        foreground == destination.application.processIdentifier
          || foreground == ProcessInfo.processInfo.processIdentifier
      else {
        // Never take focus back from a new recipient to display the fallback.
        pendingCopy = selection
        return
      }
      let detail =
        TextPasteController.session.couldNotPreserveClipboard
        ? "Your clipboard is too large or could not be saved safely. It was left unchanged."
        : "The original selection may have changed, or this app couldn’t accept the item."
      offerCopy(selection, detail: detail)
    }
  }

  private func offerCopy(_ selection: EmojiSelection, detail: String) {
    let alert = NSAlert()
    alert.messageText = "Couldn’t Insert Item"
    alert.informativeText = detail
    alert.addButton(withTitle: "Copy")
    alert.addButton(withTitle: "Cancel")
    NSApp.activate()
    if alert.runModal() == .alertFirstButtonReturn { copy(selection) }
  }

  private func copy(_ selection: EmojiSelection) {
    let request = TextPasteController.session.beginRequest()
    Task {
      if !(await copyToClipboard(selection, request: request)),
        TextPasteController.session.isLatest(request)
      {
        showError(
          "Couldn’t Copy Item",
          detail: "The clipboard or original item changed. Check the original and try again.")
      }
    }
  }

  private func copyToClipboard(_ selection: EmojiSelection) async -> Bool {
    let session = TextPasteController.session
    let request = session.beginRequest()
    let copied = await copyToClipboard(selection, request: request)
    return copied || !session.isLatest(request)
  }

  private func copyToClipboard(
    _ selection: EmojiSelection, request: TextPasteController.Session.Request
  ) async -> Bool {
    let session = TextPasteController.session
    guard session.isPending(request), let delivery = await usageStore.delivery(for: selection),
      session.isPending(request),
      let payload = await TextPasteController.Payload.prepare(selection, data: delivery.data),
      usageStore.contains(delivery), session.isPending(request)
    else { return false }
    if session.copy(payload, request: request) { return true }
    guard session.couldNotPreserveClipboard, session.isPending(request) else { return false }
    let alert = NSAlert()
    alert.messageText = "Replace Current Clipboard?"
    alert.informativeText =
      "Your clipboard is too large or couldn’t be read. Its contents cannot be restored if the copy fails."
    alert.addButton(withTitle: "Cancel")
    alert.addButton(withTitle: "Replace Clipboard").hasDestructiveAction = true
    guard alert.runModal() == .alertSecondButtonReturn else { return true }
    return usageStore.contains(delivery) && session.replaceClipboard(payload, request: request)
  }

  private func openSettings(
    page: MojiMojiSettingsView.Page? = nil, connection: EmojiSearchProvider? = nil
  ) {
    opening?.cancel()
    if let page {
      settingsPage = page
      searchConnection = connection
    }
    let initiatingApplication = NSWorkspace.shared.frontmostApplication
    sessionID = UUID()
    let request = sessionID
    genmojiCapture?.cancel()
    genmojiCapture = nil
    searchServices.endSession()
    panel?.close()
    panel = nil
    searchStore.clearQuery()
    usageStore.refreshLibrary()
    if settingsWindow == nil {
      let window = NSWindow(
        contentRect: .init(x: 0, y: 0, width: 800, height: 580),
        styleMask: [.titled, .closable, .miniaturizable, .resizable],
        backing: .buffered, defer: false)
      window.title = "Moji Moji Settings"
      window.identifier = MojiMojiSettingsView.windowIdentifier
      window.minSize = NSSize(width: 740, height: 560)
      window.isReleasedWhenClosed = false
      window.contentViewController = NSHostingController(
        rootView: MojiMojiSettingsView(
          settings: settings, launchAtLogin: launchAtLogin,
          clearHistory: { usageStore.clearHistory() },
          setShortcutRecording: { recording in
            if !recording { systemShortcutMonitor.shortcut = settings.openShortcut }
            systemShortcutMonitor.isSuspended = recording
          },
          page: $settingsPage, searchConnection: $searchConnection,
          library: StickerLibraryModel(
            store: usageStore,
            copy: copyToClipboard),
          genmojiLibrary: StickerLibraryModel(
            store: usageStore, collection: .genmoji,
            copy: copyToClipboard),
          onCreateGenmoji: NativeGenmoji.isAvailable
            ? { anchor in
              sessionID = UUID()
              createGenmoji(
                prompt: "", destination: nil,
                appKitAnchor: CGRect(
                  x: anchor.midX, y: anchor.minY, width: 1, height: anchor.height),
                onFinish: restoreSettingsAfterGenmoji)
            } : nil,
          onSearchCredentialsChanged: searchServices.credentialsDidChange,
          multilingualModel: multilingualModel,
          onRemoveMultilingualModel: {
            await searchServices.releaseMultilingualResources()
            try await multilingualModel?.remove()
          }))
      window.center()
      settingsWindow = window
    }
    guard let window = settingsWindow else { return }
    RunLoop.main.perform(inModes: [.default]) {
      MainActor.assumeIsolated {
        _ = Task { @MainActor in
          guard sessionID == request, settingsWindow === window,
            canFinishSettingsRequest(from: initiatingApplication)
          else { return }
          if window.isMiniaturized { window.deminiaturize(nil) }
          window.makeKeyAndOrderFront(nil)
          guard sessionID == request, settingsWindow === window, window.isVisible,
            canFinishSettingsRequest(from: initiatingApplication)
          else { return }
          NSApp.activate(ignoringOtherApps: true)
          for _ in 0..<25 {
            guard sessionID == request, settingsWindow === window, window.isVisible,
              canFinishSettingsRequest(from: initiatingApplication)
            else { return }
            if NSApp.isActive,
              NSWorkspace.shared.frontmostApplication?.processIdentifier
                == ProcessInfo.processInfo.processIdentifier
            {
              window.makeKeyAndOrderFront(nil)
              return
            }
            do { try await Task.sleep(for: .milliseconds(20)) } catch { return }
          }
        }
      }
    }
  }

  private func canFinishSettingsRequest(from initiatingApplication: NSRunningApplication?) -> Bool {
    guard let foreground = NSWorkspace.shared.frontmostApplication else { return false }
    return foreground.processIdentifier == ProcessInfo.processInfo.processIdentifier
      || foreground.processIdentifier == initiatingApplication?.processIdentifier
  }

  private func restoreSettingsAfterGenmoji() {
    guard settingsWindow?.isVisible == true else { return }
    let foreground = NSWorkspace.shared.frontmostApplication
    if foreground?.processIdentifier == ProcessInfo.processInfo.processIdentifier
      || foreground?.bundleIdentifier == "com.apple.CharacterPaletteIM"
    {
      NSApp.activate()
      settingsWindow?.makeKeyAndOrderFront(nil)
    } else {
      settingsWindow?.orderBack(nil)
    }
  }

  private func showError(_ title: String, detail: String) {
    let alert = NSAlert()
    alert.messageText = title
    alert.informativeText = detail
    alert.addButton(withTitle: "OK")
    NSApp.activate()
    alert.runModal()
  }
}

private final class ClipboardLifecycle: NSObject, NSApplicationDelegate {
  func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    guard !TextPasteController.session.restorePendingClipboard() else { return .terminateNow }
    let alert = NSAlert()
    alert.messageText = "Couldn’t Restore Clipboard"
    alert.informativeText =
      "Cancel to retry from the menu bar. Quitting discards the saved clipboard."
    alert.addButton(withTitle: "Cancel")
    alert.addButton(withTitle: "Quit Anyway").hasDestructiveAction = true
    return alert.runModal() == .alertSecondButtonReturn ? .terminateNow : .terminateCancel
  }

  func applicationWillTerminate(_ notification: Notification) {
    TextPasteController.session.restorePendingClipboard()
  }
}
