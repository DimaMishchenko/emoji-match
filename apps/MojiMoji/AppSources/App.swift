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
  private let deliveryNotice = DeliveryNotice()
  @State private var settings: AppSettings
  private let launchAtLogin = LaunchAtLogin()
  private let shouldConfigureLoginItem: Bool
  @State private var panel: MojiMojiPanel<MojiMojiView>?
  @State private var settingsWindow: NSWindow?
  @State private var settingsPage: MojiMojiSettingsView.Page? = .general
  @State private var searchDestination: EmojiSearchSettingsDestination?
  @State private var sessionID = UUID()
  @State private var opening: Task<Void, Never>?
  @State private var genmojiCapture: GenmojiCaptureSession?
  private let searchStore = EmojiSearchStore(preparingInBackground: true)
  private let usageStore: EmojiUsageStore
  private let systemShortcutMonitor = SystemShortcutMonitor()
  private let searchServices: EmojiSearchServices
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
          let model = try? EmojiMultilingualModelStore.live(
            applicationSupportRoot: directory.appending(path: "models"))
          _settings = State(
            initialValue: AppSettings(
              defaults: defaults, prefix: "verification.settings",
              credentialService: suite + ".search", credentialDirectory: directory,
              multilingualModel: model))
          usageStore = EmojiUsageStore(
            defaults: defaults, storageKey: "verification.history",
            libraryDirectory: directory.appendingPathComponent("library"),
            preparesInBackground: true)
          searchServices = Self.makeSearchServices(model: model)
          return
        }
      }
    #endif
    let environment = ProcessInfo.processInfo.environment
    shouldConfigureLoginItem =
      environment["XCTestConfigurationFilePath"] == nil && environment["XCTestBundlePath"] == nil
    usageStore = EmojiUsageStore(preparesInBackground: true)
    let model = try? EmojiMultilingualModelStore.live(
      applicationSupportRoot: AppIdentity.applicationSupport.appending(path: "Models"))
    _settings = State(initialValue: AppSettings(multilingualModel: model))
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
            deliveryNotice.prepareForMenu()
            deliveryNotice.show(
              "Couldn’t restore the clipboard", symbol: "doc.on.clipboard", tone: .error)
          }
        }
      }
      if let pendingCopy {
        Button("Copy Last Selection") {
          deliveryNotice.prepareForMenu()
          copy(pendingCopy)
          self.pendingCopy = nil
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
      .task {
        _ = try? await settings.multilingualModel?.availableResourceDirectory()
      }
      .onChange(of: settings.multilingualSearchEnabled) { _, enabled in
        if !enabled { Task { await searchServices.releaseMultilingualResources() } }
      }
      .onChange(of: settings.openShortcut, initial: true) { _, shortcut in
        systemShortcutMonitor.shortcut = shortcut
      }
      .onChange(of: pendingCopy.map { usageStore.containsOriginal($0) }) { _, exists in
        if exists == false { pendingCopy = nil }
      }
    }
    .menuBarExtraStyle(.menu)
  }

  private func openMojiMoji(queryOverride: String? = nil) {
    deliveryNotice.dismiss()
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
      let appKitAnchor = anchor.map {
        MojiMojiPanelGeometry.appKitRect(
          fromTopLeftRect: $0, primaryScreenHeight: NSScreen.screens.first?.frame.maxY ?? 0)
      }
      presentPicker(
        request: request, appKitAnchor: appKitAnchor, captured: captured,
        queryOverride: queryOverride)
    }
  }

  private func presentPicker(
    request: UUID, appKitAnchor: CGRect?, captured: InsertionDestination?, queryOverride: String?
  ) {
    let recipient = captured?.application ?? NSWorkspace.shared.frontmostApplication
    let size = CGSize(
      width: EmojiPickerMetrics.contentWidth, height: EmojiPickerMetrics.expandedHeight)
    let initialQuery = queryOverride ?? captured?.selectedText ?? ""
    let prefilled = !initialQuery.isEmpty
    let searchModels = searchServices.models(settings: settings, prefilled: prefilled)
    let panel = MojiMojiPanel(
      contentSize: size,
      onClose: { frame in
        PickerPerformance.mark("Closed")
        for source in searchModels { source.model.invalidate() }
        guard sessionID == request else { return }
        deliveryNotice.prepare(.inPicker(frame, anchor: appKitAnchor), recipient: recipient)
        searchServices.endSession()
        searchStore.clearQuery()
        self.panel = nil
      }
    ) { close in
      MojiMojiView(
        contentWidth: size.width,
        settings: settings,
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
        onCreateGenmoji: { prompt in
          guard request == sessionID else { return }
          settingsWindow?.orderOut(nil)
          close()
          createGenmoji(prompt: prompt, destination: captured, appKitAnchor: appKitAnchor)
        },
        onClose: close,
        initialQuery: initialQuery,
        allowsRichContent: captured?.allowsRichContent ?? true,
        defaultSkinTone: settings.defaultSkinTone,
        onCopySelection: { selection in
          guard sessionID == request, let frame = self.panel?.pickerFrame else { return }
          deliveryNotice.prepare(.beside(frame), recipient: recipient)
          copy(selection)
        },
        searchModels: searchModels,
        onClearQuery: searchServices.clearQuery,
        onOpenSettings: { page, destination in
          guard request == sessionID else { return }
          openSettings(page: page, destination: destination)
        }
      )
    }
    self.panel = panel
    PickerPerformance.mark("PanelBuilt")
    panel.show(appKitAnchor: appKitAnchor)
    PickerPerformance.mark("Shown")
  }

  private func createGenmoji(
    prompt: String, destination: InsertionDestination?, appKitAnchor: CGRect?,
    onFinish: (() -> Void)? = nil
  ) {
    genmojiCapture?.cancel()
    if onFinish != nil, let appKitAnchor {
      deliveryNotice.prepare(.beside(appKitAnchor), recipient: .current)
    }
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
        let full = error as? EmojiLibraryStorage.LibraryError == .quotaExceeded
        let message = full ? "Library full. Genmoji wasn’t saved." : "Couldn’t save Genmoji"
        Task {
          let payload = await TextPasteController.Payload.prepare(unsaved: glyph)
          await waitForCreatorToClose()
          guard sessionID == request else { return }
          _ = destination?.activatedForDelivery(afterGenmoji: true)
          onFinish?()
          guard let payload else {
            deliveryNotice.show(message, symbol: "archivebox", tone: .error)
            return
          }
          deliveryNotice.show(
            message, symbol: "archivebox", actionTitle: "Copy",
            action: {
              guard sessionID == request else { return }
              let write = TextPasteController.session.beginRequest()
              if !copyToClipboard(payload, request: write, isCurrent: { sessionID == request }),
                sessionID == request
              {
                showCopyFailure(for: write)
              }
            })
        }
      }
    }
    capture.onCancel = {
      guard sessionID == request else { return }
      genmojiCapture = nil
      _ = destination?.activatedForDelivery(afterGenmoji: true)
      onFinish?()
    }
    capture.onError = { failure in
      guard sessionID == request else { return }
      genmojiCapture = nil
      Task {
        await waitForCreatorToClose()
        guard sessionID == request else { return }
        _ = destination?.activatedForDelivery(afterGenmoji: true)
        onFinish?()
        let text = "Couldn’t open Genmoji"
        let symbol = "exclamationmark.triangle"
        if failure == .creatorEntryUnavailable || failure == .prohibitedActivationPolicy {
          deliveryNotice.show(text, symbol: symbol, tone: .error)
          return
        }
        deliveryNotice.show(
          text, symbol: symbol, tone: .error, actionTitle: "Retry",
          action: {
            guard sessionID == request else { return }
            createGenmoji(
              prompt: prompt, destination: destination, appKitAnchor: appKitAnchor,
              onFinish: onFinish)
          })
      }
    }
    #if DEBUG
      capture.onDiagnostic = { diagnostic in
        FileHandle.standardError.write(
          Data("Genmoji capture: \(diagnostic.phase.rawValue) \(diagnostic.message)\n".utf8))
      }
    #endif
    capture.start(prompt: prompt, anchorRect: appKitAnchor)
  }

  private func waitForCreatorToClose() async {
    for _ in 0..<25 {
      guard GenmojiCaptureSession.paletteIsFrontmost else { return }
      do { try await Task.sleep(for: .milliseconds(20)) } catch { return }
    }
  }

  private func deliver(
    _ selection: EmojiSelection, to destination: InsertionDestination?, afterGenmoji: Bool = false
  ) {
    let request = sessionID
    let session = TextPasteController.session
    let write = session.beginRequest()
    PickerPerformance.mark("Delivery")
    Task {
      if afterGenmoji { await waitForCreatorToClose() }
      guard sessionID == request, session.isPending(write) else { return }
      let canInsert =
        destination?.initialSelectedRange != nil
        && (selection.asset == nil || destination?.allowsRichContent == true)
      let recipient =
        canInsert ? destination?.activatedForDelivery(afterGenmoji: afterGenmoji) : nil
      if recipient != nil { PickerPerformance.mark("RecipientActivated") }
      var deadline = ContinuousClock.now.advanced(by: .milliseconds(20))
      guard let (delivery, payload) = await prepareDelivery(selection, request: write) else {
        showUnavailableOriginal(selection, session: request, write: write)
        return
      }
      guard sessionID == request else { return }
      if !canInsert {
        offerCopy(selection, reason: "Can’t insert here")
        return
      }
      if let recipient {
        for _ in 0..<25 {
          do { try await Task.sleep(until: deadline, clock: .continuous) } catch { return }
          guard sessionID == request, session.isPending(write), usageStore.contains(delivery) else {
            return
          }
          let result = session.paste(
            payload, to: recipient, request: write, focusRestored: true,
            isCurrent: { sessionID == request && usageStore.contains(delivery) })
          if result == .dispatched {
            usageStore.record(delivery)
            return
          }
          guard result == .awaitingFocus, session.isPending(write),
            sessionID == request, recipient.restoreFocus()
          else { break }
          deadline = .now.advanced(by: .milliseconds(20))
        }
      }
      guard sessionID == request, session.isUninterrupted(write), usageStore.contains(delivery)
      else { return }
      offerCopy(
        selection,
        reason: session.couldNotPreserveClipboard
          ? "Couldn’t back up the clipboard" : "Couldn’t insert item")
    }
  }

  private func prepareDelivery(
    _ selection: EmojiSelection, request: TextPasteController.Session.Request
  ) async -> (EmojiUsageStore.Delivery, TextPasteController.Payload)? {
    let session = TextPasteController.session
    guard session.isPending(request), let delivery = await usageStore.delivery(for: selection),
      session.isPending(request), usageStore.contains(delivery),
      let payload = await TextPasteController.Payload.prepare(selection, data: delivery.data),
      session.isPending(request), usageStore.contains(delivery)
    else { return nil }
    return (delivery, payload)
  }

  private func showUnavailableOriginal(
    _ selection: EmojiSelection, session: UUID, write: TextPasteController.Session.Request
  ) {
    guard sessionID == session, TextPasteController.session.isPending(write),
      selection.asset != nil, usageStore.containsOriginal(selection)
    else { return }
    usageStore.refreshLibrary()
    let page: MojiMojiSettingsView.Page = usageStore.isGenmoji(selection) ? .genmoji : .stickers
    deliveryNotice.show(
      "Original unavailable", symbol: "exclamationmark.triangle", tone: .error,
      actionTitle: page.rawValue + "…",
      action: {
        guard sessionID == session, usageStore.containsOriginal(selection) else { return }
        openSettings(page: page)
      })
  }

  private func offerCopy(_ selection: EmojiSelection, reason: String) {
    let request = sessionID
    deliveryNotice.show(
      reason, symbol: "doc.on.doc", actionTitle: "Copy",
      action: {
        guard sessionID == request, usageStore.containsOriginal(selection) else { return }
        copy(selection)
      },
      onLeave: {
        guard sessionID == request, usageStore.containsOriginal(selection) else { return }
        pendingCopy = selection
      })
  }

  private func copy(_ selection: EmojiSelection) {
    let origin = sessionID
    let write = TextPasteController.session.beginRequest()
    Task {
      guard let (delivery, payload) = await prepareDelivery(selection, request: write) else {
        showUnavailableOriginal(selection, session: origin, write: write)
        return
      }
      let current = { sessionID == origin && usageStore.contains(delivery) }
      guard !copyToClipboard(payload, request: write, isCurrent: current), current() else { return }
      showCopyFailure(for: write)
    }
  }

  private func showCopyFailure(for request: TextPasteController.Session.Request) {
    guard TextPasteController.session.isUninterrupted(request) else { return }
    deliveryNotice.show("Couldn’t copy item", symbol: "doc.on.doc", tone: .error)
  }

  private func copyToClipboard(_ selection: EmojiSelection) async -> Bool {
    let session = TextPasteController.session
    let origin = sessionID
    let request = session.beginRequest()
    let current = { sessionID == origin && usageStore.containsOriginal(selection) }
    guard let (_, payload) = await prepareDelivery(selection, request: request) else {
      return !session.isUninterrupted(request) || !current()
    }
    return copyToClipboard(payload, request: request, isCurrent: current)
      || !session.isUninterrupted(request) || !current()
  }

  private func copyToClipboard(
    _ payload: TextPasteController.Payload, request: TextPasteController.Session.Request,
    isCurrent: () -> Bool
  ) -> Bool {
    let session = TextPasteController.session
    guard isCurrent(), session.isPending(request) else { return false }
    if session.copy(payload, request: request, isCurrent: isCurrent) { return true }
    guard session.couldNotPreserveClipboard, isCurrent(), session.isPending(request) else {
      return false
    }
    let alert = NSAlert()
    alert.messageText = "Replace the Clipboard?"
    alert.informativeText = "Your current clipboard can’t be restored if copying fails."
    alert.addButton(withTitle: "Cancel")
    alert.addButton(withTitle: "Replace Clipboard").hasDestructiveAction = true
    guard alert.runModal() == .alertSecondButtonReturn else { return true }
    return session.replaceClipboard(payload, request: request, isCurrent: isCurrent)
  }

  private func openSettings(
    page: MojiMojiSettingsView.Page? = nil, destination: EmojiSearchSettingsDestination? = nil
  ) {
    deliveryNotice.dismiss()
    opening?.cancel()
    if let page { settingsPage = page }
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
          page: $settingsPage, searchDestination: $searchDestination,
          library: StickerLibraryModel(
            store: usageStore,
            copy: copyToClipboard),
          genmojiLibrary: StickerLibraryModel(
            store: usageStore, collection: .genmoji,
            copy: copyToClipboard),
          onCreateGenmoji: { anchor in
            sessionID = UUID()
            createGenmoji(
              prompt: "", destination: nil,
              appKitAnchor: CGRect(
                x: anchor.midX, y: anchor.minY, width: 1, height: anchor.height),
              onFinish: restoreSettingsAfterGenmoji)
          },
          searchServices: searchServices,
          onRemoveMultilingualModel: {
            await searchServices.releaseMultilingualResources()
            try await settings.multilingualModel?.remove()
            settings.pickerHints.snoozeRecommendation(.multilingual)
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
              searchDestination = destination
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
