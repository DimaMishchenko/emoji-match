import AVFoundation
import DesignSystem
import SwiftUI

struct OnboardingAccessPreview: View {
  let isVisible: Bool

  @Environment(\.colorScheme) private var scheme
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
  @State private var playbackChoice: Bool?

  private var autoplay: Bool { !reduceMotion && !voiceOver && OnboardingMotion.canAnimate }
  private var playing: Bool { playbackChoice ?? autoplay }

  var body: some View {
    let appearance = scheme == .dark ? "Dark" : "Light"
    if let url = Bundle.main.url(
      forResource: "PermissionWalkthrough-\(appearance)", withExtension: "mp4")
    {
      PermissionMovie(url: url, playing: playing && isVisible)
        .id(url)
        .allowsHitTesting(false)
        .frame(width: 560, height: 224)
        .clipShape(.rect(cornerRadius: .ds.radius.lg))
        .shadow(.ds.raised)
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isStaticText)
        .accessibilityLabel(
          "Preview. Click plus, choose Moji Moji under Recently Requested, then click Override System Protections. Review all five warnings as you scroll down. Click OK for each, then click Allow."
        )
        .overlay(alignment: .topTrailing) {
          Button {
            playbackChoice = !playing
          } label: {
            Image(systemName: playing ? "pause.fill" : "play.fill")
              .font(.system(size: 12, weight: .semibold))
              .frame(width: 30, height: 30)
              .background(.regularMaterial, in: .circle)
              .contentShape(.circle)
          }
          .buttonStyle(.plain)
          .accessibilityLabel(playing ? "Pause preview" : "Play preview")
          .help(playing ? "Pause preview" : "Play preview")
          .padding(.ds.spacing.xs)
        }
        .onChange(of: autoplay) { playbackChoice = nil }
    } else {
      OnboardingAppIcon(size: 94)
    }
  }
}

private struct PermissionMovie: NSViewRepresentable {
  let url: URL
  let playing: Bool

  final class Coordinator {
    let player = AVQueuePlayer()
    let looper: AVPlayerLooper

    init(url: URL) {
      player.isMuted = true
      player.allowsExternalPlayback = false
      looper = AVPlayerLooper(player: player, templateItem: AVPlayerItem(url: url))
    }
  }

  func makeCoordinator() -> Coordinator { Coordinator(url: url) }

  func makeNSView(context: Context) -> NSView {
    let view = NSView()
    view.layer = AVPlayerLayer(player: context.coordinator.player)
    view.wantsLayer = true
    return view
  }

  func updateNSView(_ view: NSView, context: Context) {
    let player = context.coordinator.player
    if playing { player.play() } else { player.pause() }
  }

  static func dismantleNSView(_ view: NSView, coordinator: Coordinator) {
    coordinator.player.pause()
    coordinator.looper.disableLooping()
  }
}
