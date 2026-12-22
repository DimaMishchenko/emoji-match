import DesignSystem
import SwiftUI

struct EmojiMultilingualModelSettings: View {
  let model: EmojiMultilingualModelStore?
  @Binding var enabled: Bool
  let onRemove: () async throws -> Void
  @State private var removalError: String?
  @State private var removing = false

  var body: some View {
    HStack {
      Text(EmojiSearchProvider.multilingual.sourceName)
        .help(EmojiSearchProvider.multilingual.title)
      Spacer()
      if let model {
        switch model.state {
        case .notInstalled, .failed:
          MultilingualDownloadButton(model: model, showInPicker: $enabled)
        case .downloading(let progress):
          ProgressView(value: progress)
            .frame(width: 80)
            .accessibilityLabel("Downloading multilingual suggestions")
          Text(progress, format: .percent.precision(.fractionLength(0)))
            .monospacedDigit()
          cancelButton(model)
        case .installing:
          ProgressView("Installing…").controlSize(.small)
          cancelButton(model)
        case .checking, .cancelling:
          ProgressView().controlSize(.small)
            .accessibilityLabel(model.state == .checking ? "Checking model" : "Cancelling download")
        case .ready:
          Button("Remove", role: .destructive) {
            removing = true
            Task {
              defer { removing = false }
              do { try await onRemove() } catch { removalError = error.localizedDescription }
            }
          }
          .help("Remove the downloaded E5 model from this Mac.")
          .disabled(removing)
          Toggle(EmojiSearchProvider.multilingual.sourceName, isOn: $enabled)
            .labelsHidden()
            .disabled(removing)
        }
      } else {
        Text("Unavailable")
      }
    }
    .task {
      if let model, model.state == .notInstalled {
        _ = try? await model.availableResourceDirectory(recheck: true)
      }
    }
    .alert(
      "Couldn’t remove the model",
      isPresented: Binding(get: { removalError != nil }, set: { if !$0 { removalError = nil } })
    ) {
      Button("OK") { removalError = nil }
    } message: {
      Text(removalError ?? "")
    }
    if case .failed(let reason) = model?.state {
      Label(reason, systemImage: "exclamationmark.triangle")
        .foregroundStyle(Color.ds.danger)
        .fixedSize(horizontal: false, vertical: true)
    }
  }

  private func cancelButton(_ model: EmojiMultilingualModelStore) -> some View {
    Button("Cancel") { Task { await model.cancel() } }
      .accessibilityLabel("Cancel multilingual download")
  }
}

struct MultilingualDownloadButton: View {
  let model: EmojiMultilingualModelStore
  var showInPicker: Binding<Bool>?
  @Environment(\.mojiMojiPresentation) private var presentation

  var body: some View {
    let size = (Double(model.downloadBytes) / 1_000_000).rounded().formatted() + " MB"
    let help = "Download E5 from GitHub without sending searches. " + model.downloadSummary
    let title = model.state == .notInstalled ? "Download \(size)" : "Retry Download"
    Group {
      if let showInPicker {
        Menu(title) {
          Toggle("Show Download in Picker", isOn: showInPicker)
        } primaryAction: {
          model.startDownload()
        }
      } else {
        Button(title) {
          model.startDownload()
          presentation?.restoreSearchFocus()
        }
      }
    }
    .fixedSize()
    .help(help)
    .accessibilityHint(help)
  }
}

enum EmojiMultilingualModelFeedback {
  static let unavailableMessage =
    "Multilingual suggestions unavailable"

  static func canDownload(_ state: EmojiMultilingualModelStore.State?) -> Bool {
    switch state {
    case .notInstalled?, .failed?: true
    default: false
    }
  }

  static func result(
    _ result: EmojiSearchProviderResult, state: EmojiMultilingualModelStore.State?
  ) -> EmojiSearchProviderResult {
    guard result.provider == .multilingual else { return result }
    switch state {
    case .ready?: return result
    case .checking?: return progress("Checking…")
    case .downloading(let fraction)?:
      return progress("Downloading \(Int(min(1, max(0, fraction)) * 100))%")
    case .installing?: return progress("Installing…")
    case .cancelling?: return progress("Cancelling…")
    case .notInstalled?:
      let issue = EmojiSearchIssue(.modelNotInstalled)
      return .init(provider: .multilingual, matches: [], failure: issue.message, issue: issue)
    case .failed(let message)?:
      return .init(
        provider: .multilingual, matches: [], failure: message,
        issue: EmojiSearchIssue(.modelNotInstalled))
    case nil:
      return .init(provider: .multilingual, matches: [], failure: unavailableMessage)
    }
  }

  static func shouldRefresh(
    previous: EmojiMultilingualModelStore.State?, current: EmojiMultilingualModelStore.State?,
    result: EmojiSearchProviderResult
  ) -> Bool {
    guard current == .ready, previous != .ready, result.provider == .multilingual else {
      return false
    }
    switch previous {
    case .checking?:
      return !result.isPending && !result.isLoading && result.issue?.kind == .modelNotInstalled
    case .installing?, .downloading?: return true
    default: return false
    }
  }

  private static func progress(_ message: String) -> EmojiSearchProviderResult {
    .init(provider: .multilingual, matches: [], isLoading: true, progressMessage: message)
  }
}
