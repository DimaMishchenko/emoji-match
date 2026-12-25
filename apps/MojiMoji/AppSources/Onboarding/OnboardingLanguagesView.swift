import DesignSystem
import SwiftUI

nonisolated struct OnboardingLanguages {
  struct Example: Equatable {
    let query: String
    let emoji: String
  }

  let title: String
  let examples: [Example]

  static var preferred: Self? { Self(identifiers: Locale.preferredLanguages) }

  init?(identifiers: [String]) {
    var codes: [String] = []
    for identifier in identifiers {
      guard let code = Locale.Language(identifier: identifier).languageCode?.identifier,
        code != "en", code != "und", !codes.contains(code)
      else { continue }
      codes.append(code)
    }
    guard !codes.isEmpty else { return nil }

    let localized = codes.compactMap { Self.samples[$0] }
    let names = codes.filter { Self.samples[$0] != nil }
      .compactMap { Locale(identifier: "en").localizedString(forLanguageCode: $0) }
    switch names.count {
    case 1: title = "Search in \(names[0]), too."
    case 2: title = "Search in \(names[0]) and \(names[1])."
    default: title = "Search in more languages."
    }
    let phrases = localized.compactMap(\.first) + localized.flatMap { $0.dropFirst() }
    let fallback = [("おやすみ", "😴"), ("fiesta", "🥳"), ("gato", "🐈")]
    examples = (phrases.isEmpty ? fallback : phrases).prefix(3).map(Example.init)
  }

  private static let samples: [String: [(String, String)]] = [
    "ru": [("я в шоке", "😲"), ("с днём рождения", "🎂"), ("кот", "🐈")],
    "ja": [("おやすみ", "😴"), ("猫", "🐈"), ("おはよう", "🌅")],
    "es": [("fiesta", "🥳"), ("gato", "🐈"), ("buenos días", "🌅")],
    "uk": [("кава", "☕"), ("кіт", "🐈"), ("дякую", "🙏")],
    "fr": [("bonjour", "👋"), ("merci", "🙏"), ("chat", "🐈")],
    "ko": [("좋은 아침", "🌅"), ("감사합니다", "🙏"), ("고양이", "🐈")],
    "zh": [("早上好", "🌅"), ("你好", "👋"), ("猫", "🐈")],
    "de": [("guten Morgen", "🌅"), ("hallo", "👋"), ("Katze", "🐈")],
    "it": [("buongiorno", "🌅"), ("grazie", "🙏"), ("gatto", "🐈")],
    "pt": [("bom dia", "🌅"), ("festa", "🥳"), ("gato", "🐈")],
    "nl": [("goedemorgen", "🌅"), ("feest", "🥳"), ("kat", "🐈")],
    "ar": [("صباح الخير", "🌅"), ("شكرا", "🙏"), ("قطة", "🐈")],
    "tr": [("günaydın", "🌅"), ("teşekkürler", "🙏"), ("kedi", "🐈")],
    "hi": [("सुप्रभात", "🌅"), ("धन्यवाद", "🙏"), ("बिल्ली", "🐈")],
    "id": [("selamat pagi", "🌅"), ("terima kasih", "🙏"), ("kucing", "🐈")],
    "fil": [("magandang umaga", "🌅"), ("salamat", "🙏"), ("pusa", "🐈")],
    "th": [("สวัสดีตอนเช้า", "🌅"), ("ขอบคุณ", "🙏"), ("แมว", "🐈")],
    "cs": [("dobré ráno", "🌅"), ("káva", "☕"), ("kočka", "🐈")],
    "pl": [("dziękuję", "🙏"), ("kawa", "☕"), ("kot", "🐈")],
    "vi": [("cảm ơn", "🙏"), ("cà phê", "☕"), ("mèo", "🐈")],
    "sv": [("god morgon", "🌅"), ("kaffe", "☕"), ("katt", "🐈")],
    "da": [("godmorgen", "🌅"), ("kaffe", "☕"), ("kat", "🐈")],
    "he": [("בוקר טוב", "🌅"), ("קפה", "☕"), ("חתול", "🐈")],
    "el": [("καλημέρα", "🌅"), ("καφές", "☕"), ("γάτα", "🐈")]
  ]
}

struct OnboardingLanguagesView: View {
  let controller: OnboardingController
  @State private var checking = true
  private let languages = OnboardingLanguages.preferred

  var body: some View {
    Group {
      if let languages, let model = controller.multilingualModel, !checking {
        switch model.state {
        case .notInstalled:
          if controller.settings.onboarding.languages == .downloading {
            retry(nil)
          } else {
            offer(languages, model: model)
          }
        case .checking, .cancelling:
          ProgressView().accessibilityLabel("Checking the language pack")
        case .downloading(let fraction):
          progress(model, fraction: fraction)
        case .installing:
          progress(model, fraction: nil)
        case .failed(let reason):
          retry(reason)
        case .ready:
          OnboardingPage {
            VStack(spacing: .ds.spacing.xl) {
              Text("🌎").font(.system(size: 66)).accessibilityHidden(true)
              OnboardingHeading("More languages are ready.", subtitle: "You can search offline.")
              if let sample = languages.examples.first { example(sample) }
              Button("Continue") { controller.continueAfterLanguages(.accepted) }
                .buttonStyle(OnboardingPrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
            }
          }
        }
      } else {
        ProgressView().accessibilityLabel("Checking the language pack")
      }
    }
    .task {
      guard let model = controller.multilingualModel, languages != nil else {
        controller.continueAfterLanguages(.skipped)
        return
      }
      if model.state == .notInstalled || model.state == .checking {
        _ = try? await model.availableResourceDirectory(recheck: true)
      }
      guard !Task.isCancelled, controller.settings.onboarding.step == .languages else { return }
      if model.state == .ready {
        if controller.settings.onboarding.languages == .downloading {
          controller.settings.multilingualSearchEnabled = true
        }
        controller.continueAfterLanguages(.accepted)
      } else {
        checking = false
      }
    }
  }

  private func example(_ sample: OnboardingLanguages.Example) -> some View {
    HStack(spacing: .ds.spacing.sm) {
      Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
      Text(sample.query).font(.system(size: 18, weight: .medium))
      Spacer()
      Text(sample.emoji).font(.system(size: 30))
    }
    .padding(.horizontal, .ds.spacing.lg)
    .frame(width: 336, height: 56)
    .onboardingCard(cornerRadius: 16)
    .accessibilityElement(children: .combine)
  }

  private func offer(
    _ languages: OnboardingLanguages, model: EmojiMultilingualModelStore
  ) -> some View {
    let size = (Double(model.downloadBytes) / 1_000_000).rounded().formatted() + " MB"
    return OnboardingPage(onBack: { controller.settings.onboarding.step = .mac }) {
      VStack(spacing: .ds.spacing.xxl) {
        OnboardingHeading(languages.title, subtitle: "One download. Works offline.")
        VStack(spacing: .ds.spacing.sm) {
          ForEach(languages.examples.indices, id: \.self) { index in
            example(languages.examples[index])
          }
        }
        HStack(spacing: .ds.spacing.sm) {
          Button("Not now", action: controller.skipLanguages)
            .buttonStyle(OnboardingSecondaryButtonStyle())
          Button(action: controller.download) {
            Label("Download \(size)", systemImage: "arrow.down.to.line")
          }
          .buttonStyle(OnboardingPrimaryButtonStyle())
          .keyboardShortcut(.defaultAction)
          .help("Download from GitHub. " + model.downloadSummary)
        }
      }
    }
  }

  private func progress(_ model: EmojiMultilingualModelStore, fraction: Double?) -> some View {
    OnboardingPage {
      VStack(spacing: .ds.spacing.xl) {
        Text("🌎").font(.system(size: 66)).accessibilityHidden(true)
        OnboardingHeading(fraction == nil ? "Installing languages…" : "Adding languages…")
        if let fraction {
          ProgressView(value: fraction)
            .frame(width: 310)
            .accessibilityLabel("Language pack")
          Text(fraction, format: .percent.precision(.fractionLength(0))).monospacedDigit()
        } else {
          ProgressView()
        }
        HStack(spacing: .ds.spacing.md) {
          Button("Cancel download") {
            controller.settings.onboarding.languages = .undecided
            Task { await model.cancel() }
          }
          .buttonStyle(.link)
          Button("Continue in background") { controller.continueAfterLanguages(.accepted) }
            .buttonStyle(OnboardingPrimaryButtonStyle())
            .keyboardShortcut(.defaultAction)
        }
      }
    }
  }

  private func retry(_ reason: String?) -> some View {
    OnboardingPage {
      VStack(spacing: .ds.spacing.xl) {
        Text(reason == nil ? "📡" : "🌎").font(.system(size: 66)).accessibilityHidden(true)
        OnboardingHeading(
          reason == nil ? "Download paused." : "Couldn’t add these languages.",
          subtitle: reason ?? "English search still works offline.")
        HStack(spacing: .ds.spacing.sm) {
          Button("Later", action: controller.skipLanguages)
            .buttonStyle(OnboardingSecondaryButtonStyle())
          Button("Try again", action: controller.download)
            .buttonStyle(OnboardingPrimaryButtonStyle())
            .keyboardShortcut(.defaultAction)
        }
      }
    }
  }
}
