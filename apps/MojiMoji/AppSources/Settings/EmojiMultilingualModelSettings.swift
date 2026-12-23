import DesignSystem
import SwiftUI

struct EmojiMultilingualModelSettings: View {
  @Bindable var settings: AppSettings
  private var model: EmojiMultilingualModelStore? { settings.multilingualModel }
  let onDownload: () -> Void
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
          downloadButton(model)
        case .downloading(let progress):
          ProgressView(value: progress)
            .frame(width: 80)
            .accessibilityLabel("Downloading multilingual search")
          Text(progress, format: .percent.precision(.fractionLength(0)))
            .monospacedDigit()
          cancelButton(model)
        case .installing:
          SearchSettingsProgress(title: "Installing…")
          cancelButton(model)
        case .checking, .cancelling:
          ProgressView().controlSize(.small)
            .accessibilityLabel(model.state == .checking ? "Checking model" : "Cancelling download")
        case .ready:
          Button("Remove", role: .destructive) {
            removing = true
            Task {
              defer { removing = false }
              do {
                try await onRemove()
              } catch {
                removalError = error.localizedDescription
              }
            }
          }
          .help("Remove the downloaded E5 model from this Mac.")
          .disabled(removing)
          Toggle(
            EmojiSearchProvider.multilingual.sourceName, isOn: $settings.multilingualSearchEnabled
          )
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
        .foregroundStyle(Color.ds.textPrimary, PickerHintView.Tone.error.ink)
        .fixedSize(horizontal: false, vertical: true)
    }
  }

  private func downloadButton(_ model: EmojiMultilingualModelStore) -> some View {
    let size = (Double(model.downloadBytes) / 1_000_000).rounded().formatted() + " MB"
    let help = "Download E5 from GitHub without sending searches. " + model.downloadSummary
    let title = model.state == .notInstalled ? "Download \(size)" : "Retry Download"
    return Button(title, action: onDownload)
      .fixedSize()
      .help(help)
      .accessibilityHint(help)
  }

  private func cancelButton(_ model: EmojiMultilingualModelStore) -> some View {
    Button("Cancel") { Task { await model.cancel() } }
      .accessibilityLabel("Cancel multilingual download")
  }
}
