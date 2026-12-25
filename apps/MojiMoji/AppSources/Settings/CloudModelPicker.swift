import DesignSystem
import SwiftUI

struct CloudSettingMenu<Content: View>: View {
  let title: String
  let value: String
  @ViewBuilder let content: () -> Content

  var body: some View {
    HStack {
      Text(title)
      Spacer(minLength: .ds.spacing.md)
      Menu {
        content()
      } label: {
        HStack {
          Text(value)
            .lineLimit(1)
            .truncationMode(.middle)
          Spacer(minLength: .ds.spacing.xs)
        }
        .frame(width: 166)
      }
      .menuStyle(.button)
      .accessibilityLabel(title)
      .accessibilityValue(value)
    }
  }
}

struct CloudModelPicker: View {
  let models: [CloudSearchModel]
  let selected: CloudSearchModel?
  let select: (CloudSearchModel) -> Void
  var refresh: (() -> Void)?
  var choosingForSetup = false

  var body: some View {
    let groups = CloudModelGroups(models, selectedID: selected?.id)
    let missing = selected == nil && !choosingForSetup
    CloudSettingMenu(
      title: missing ? "Model unavailable" : "Model", value: selected?.name ?? "Choose…"
    ) {
      if groups.recommended.isEmpty {
        choices(groups.other)
      } else {
        Section("Recommended") { choices(groups.recommended, recommended: true) }
        if !groups.other.isEmpty {
          Section("Other models") { choices(groups.other) }
        }
      }
      if !groups.older.isEmpty {
        Menu("Older models") { choices(groups.older) }
      }
      if let refresh {
        Divider()
        Button("Refresh Models", systemImage: "arrow.clockwise", action: refresh)
      }
    }
  }

  private func choices(_ choices: [CloudSearchModel], recommended: Bool = false) -> some View {
    ForEach(choices) { model in
      let label = recommended ? model.recommendation : nil
      let title = model.name + (label.map { " · " + $0 } ?? "")
      Toggle(
        title,
        isOn: Binding(
          get: { selected?.id == model.id },
          set: { if $0 { select(model) } }))
    }
  }
}

struct CloudResponseSpeedPicker: View {
  let provider: EmojiSearchProvider
  let model: CloudSearchModel
  @Binding var speed: SearchResponseSpeed

  var body: some View {
    if model.speeds.count > 1 {
      let usage = provider == .chatGPT ? "Uses more of your plan" : "Higher API cost"
      CloudSettingMenu(title: "Response speed", value: speed.title) {
        option(.standard)
        Section(usage) {
          ForEach(model.speeds.filter { $0 != .standard }, id: \.self) { option($0) }
        }
      }
      .accessibilityHint(usage)
    }
  }

  private func option(_ value: SearchResponseSpeed) -> some View {
    Toggle(value.title, isOn: Binding(get: { speed == value }, set: { if $0 { speed = value } }))
  }
}

private extension SearchResponseSpeed {
  var title: String {
    switch self {
    case .standard: "Standard"
    case .fast: "Fast"
    case .ultrafast: "Ultrafast"
    }
  }
}

struct CloudModelRetry: View {
  let message: String
  let retry: () -> Void

  var body: some View {
    HStack {
      Text(message).fixedSize(horizontal: false, vertical: true)
      Spacer(minLength: .ds.spacing.md)
      Button("Retry", action: retry)
    }
  }
}

struct APIModelSettings: View {
  let settings: AppSettings
  let services: EmojiSearchServices
  let connection: EmojiSearchConnection
  let credentials: EmojiSearchCredentialModel
  @State private var models: [CloudSearchModel] = []
  @State private var isLoading = true
  @State private var failure: String?
  @State private var refreshID = UUID()

  private var current: CloudSearchModel? { settings.apiModel(for: connection) }
  private var denied: Bool { credentials.blocked == .insufficientPermission }

  var body: some View {
    VStack(alignment: .leading, spacing: .ds.spacing.md) {
      if isLoading {
        SearchSettingsProgress(title: "Loading models…")
      } else if let failure {
        CloudModelRetry(message: failure) { refreshID = UUID() }
        if let current {
          HStack {
            Text("Model")
            Spacer()
            Text(current.name)
              .lineLimit(1)
              .truncationMode(.middle)
          }
        }
      } else {
        let choices = denied ? models.filter { $0.id != current?.id } : models
        if choices.isEmpty {
          Text("Replace this key to access the available model.")
        } else {
          CloudModelPicker(
            models: choices, selected: choices.first { $0.id == current?.id },
            select: { model in
              Task { await credentials.selectModel(model, settings: settings) }
            },
            refresh: { refreshID = UUID() }
          )
          .disabled(credentials.isBusy)
        }
      }
      if !denied, let current, settings.onlineProviders.contains(connection.provider),
        failure != nil || models.contains(where: { $0.id == current.id })
      {
        CloudResponseSpeedPicker(
          provider: connection.provider, model: current,
          speed: Binding(
            get: { settings.apiSpeed(for: connection) },
            set: { settings.setAPISpeed($0, for: connection) }))
      }
    }
    .task(id: refreshID) { await refresh() }
  }

  private func refresh() async {
    isLoading = true
    failure = nil
    defer { if !Task.isCancelled { isLoading = false } }
    do {
      let choices = try await services.availableModels(
        for: connection, service: settings.searchCredentialService)
      try Task.checkCancellation()
      guard credentials.connection == connection else { return }
      models = choices
      settings.reconcileAPIModels(choices, for: connection)
      if choices.isEmpty { failure = "No compatible models available." }
    } catch {
      guard !Task.isCancelled else { return }
      failure =
        switch EmojiSearchIssue.from(error).kind {
        case .insufficientPermission: "This key can’t list models."
        case .rejectedCredential: "This key was rejected. Replace it to load models."
        default: "Couldn’t load models."
        }
    }
  }
}
