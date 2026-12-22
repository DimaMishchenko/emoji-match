import DesignSystem
import SwiftUI

struct EmojiMultilingualModelSettings: View {
  let model: EmojiMultilingualModelStore?
  let onRemove: () async throws -> Void
  @State private var removalError: String?
  @State private var removing = false

  var body: some View {
    VStack(alignment: .leading, spacing: .ds.spacing.xs) {
      HStack {
        VStack(alignment: .leading) {
          Text(EmojiSearchProvider.multilingual.title)
          if let model {
            detail(model)
          } else {
            Text(EmojiMultilingualModelFeedback.unavailableMessage)
              .font(.ds.caption).foregroundStyle(Color.ds.textSecondary)
          }
        }
        Spacer()
        if let model { action(model) }
      }
      if let model, case .downloading(let progress) = model.state {
        ProgressView(value: progress)
      }
      if let removalError {
        Text(removalError).font(.ds.caption).foregroundStyle(Color.ds.textSecondary)
      }
    }
    .task {
      if let model, model.state == .notInstalled {
        _ = try? await model.availableResourceDirectory(recheck: true)
      }
    }
  }

  private func detail(_ model: EmojiMultilingualModelStore) -> some View {
    let text: String
    switch model.state {
    case .notInstalled: text = model.downloadSummary
    case .checking: text = "Checking model…"
    case .downloading(let progress):
      text = "Downloading " + progress.formatted(.percent.precision(.fractionLength(0)))
    case .installing: text = "Installing…"
    case .cancelling: text = "Cancelling…"
    case .ready: text = "Available offline"
    case .failed(let message): text = message
    }
    return Text(text).font(.ds.caption).foregroundStyle(Color.ds.textSecondary)
  }

  @ViewBuilder private func action(_ model: EmojiMultilingualModelStore) -> some View {
    switch model.state {
    case .notInstalled, .failed:
      Button(model.state == .notInstalled ? "Download" : "Try Again") { model.startDownload() }
        .help("Download E5 from GitHub without sending searches. " + model.downloadSummary)
    case .downloading, .installing:
      Button("Cancel") { Task { await model.cancel() } }
    case .checking, .cancelling:
      ProgressView().controlSize(.small)
    case .ready:
      Button("Remove", role: .destructive) {
        removing = true
        removalError = nil
        Task {
          defer { removing = false }
          do { try await onRemove() } catch { removalError = error.localizedDescription }
        }
      }
      .disabled(removing)
    }
  }
}

enum EmojiMultilingualModelFeedback {
  static let unavailableMessage =
    "The multilingual language model is unavailable in this app version."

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
    case .checking?: return progress("Checking language model…")
    case .downloading(let fraction)?:
      return progress("Downloading language model… \(Int(min(1, max(0, fraction)) * 100))%")
    case .installing?: return progress("Installing language model…")
    case .cancelling?: return progress("Cancelling language model download…")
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
