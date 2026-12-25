import SwiftUI

struct OnboardingPick {
  let emoji: String
  let choice: CGRect
  let magnifier: CGRect?
}

struct OnboardingFarewell: View {
  let motion: OnboardingMotion.Timeline
  let pick: OnboardingPick
  let origin: CGPoint
  let destination: CGPoint?

  private var time: Double { motion.elapsed }

  var body: some View {
    let capture = MotionCurve.glide(time, 0.062, 0.521)
    let launch = MotionCurve.smooth(time, 0.108, 0.526)
    let flight = MotionCurve.glide(time, 0.666, 1.365)
    let rest = CGPoint(x: origin.x + pick.choice.midX, y: origin.y + 159)
    let source = origin.y + pick.choice.midY
    let size = pick.magnifier?.width ?? 33
    let startX = pick.magnifier.map { origin.x + $0.midX - 0.126 * size } ?? (rest.x + 68)
    let startY = pick.magnifier.map { origin.y + $0.midY - 0.126 * size } ?? (source + 115)
    let lens = CGPoint(
      x: MotionCurve.cubic(startX, startX + 64, rest.x + 1, rest.x, capture),
      y: MotionCurve.cubic(startY, startY - 19, rest.y - 13, rest.y, capture))
    let point = position(from: lens, flight: flight)
    let glass =
      MotionCurve.mix(size, 182, capture) + 5 * sin(.pi * MotionCurve.progress(time, 0.497, 0.698))
    let diameter = MotionCurve.mix(glass, destination == nil ? 58 : 20, flight)
    let tilt = -11 * sin(.pi * capture) + 9 * sin(.pi * flight)
    let scale = MotionCurve.mix(pick.choice.width, 67, launch) * (1 - 0.88 * flight)
    let choice = CGPoint(x: rest.x, y: MotionCurve.mix(source, rest.y, launch))
    let fade =
      destination == nil
      ? MotionCurve.smooth(time, 0.96, 1.32) : MotionCurve.smooth(time, 1.263, 1.396)
    let visible = pick.magnifier == nil ? MotionCurve.smooth(time, 0.062, 0.225) : 1
    ZStack(alignment: .topLeading) {
      Color.clear
      if time < 0.53 {
        glyph(size: scale)
          .position(choice)
          .opacity(1 - MotionCurve.smooth(time, 0.444, 0.517))
      }
      if let destination {
        landing.position(destination)
      }
      lensView(
        size: diameter, tilt: tilt, scale: scale,
        offset: CGSize(width: choice.x - lens.x, height: choice.y - lens.y)
      )
      .position(point)
      .opacity(visible * (1 - fade))
    }
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }

  private func position(from point: CGPoint, flight: Double) -> CGPoint {
    guard let destination else { return point }
    let dx = destination.x - point.x
    return CGPoint(
      x: MotionCurve.cubic(
        point.x, point.x + 0.17 * dx, destination.x - 0.01 * dx, destination.x - 1.35, flight),
      y: MotionCurve.cubic(
        point.y, point.y + 21, MotionCurve.mix(point.y, destination.y, 0.26), destination.y - 1.35,
        flight))
  }

  private func glyph(size: Double) -> some View {
    Text(verbatim: pick.emoji)
      .font(.system(size: 122))
      .fixedSize()
      .scaleEffect(size / 122)
  }

  private func lensView(size: Double, tilt: Double, scale: Double, offset: CGSize) -> some View {
    let radius = size * 0.255
    let logoSize = size * 0.873
    let focus = MotionCurve.smooth(time, 0.08, 0.55) * (1 - MotionCurve.smooth(time, 1, 1.3))
    return ZStack {
      Circle()
        .fill(
          RadialGradient(
            colors: [.white.opacity(0.53), .cyan.opacity(0.09), .clear],
            center: .center, startRadius: 0, endRadius: size * 1.13)
        )
        .frame(width: size * 2.26, height: size * 2.26)
        .opacity(focus)
      Text(verbatim: "🔍")
        .font(.system(size: 180))
        .fixedSize()
        .shadow(color: .black.opacity(0.18), radius: 11, y: 7)
        .scaleEffect(size / 180)
        .offset(x: size * 0.126, y: size * 0.126)
        .rotationEffect(.degrees(tilt))
        .opacity(1 - MotionCurve.smooth(time, 0.646, 0.826))
      if time < 0.869 {
        glyph(size: scale * 1.15)
          .offset(x: offset.width * 1.15, y: offset.height * 1.15)
          .frame(width: radius * 2, height: radius * 2)
          .overlay(
            LinearGradient(
              colors: [.white.opacity(0.54), .clear, .clear, .blue.opacity(0.095)],
              startPoint: .topLeading, endPoint: .bottomTrailing)
          )
          .clipShape(Circle())
          .opacity(1 - MotionCurve.smooth(time, 0.705, 0.865))
      }
      Image(.menuBarIcon)
        .renderingMode(.template)
        .resizable()
        .foregroundStyle(.white)
        .frame(width: logoSize, height: logoSize)
        .mask {
          Rectangle()
            .overlay {
              Circle()
                .frame(width: logoSize * 0.56)
                .offset(x: -logoSize * 0.0794, y: -logoSize * 0.0794)
                .opacity(1 - MotionCurve.smooth(time, 0.77, 0.945))
                .blendMode(.destinationOut)
            }
            .compositingGroup()
        }
        .shadow(color: .black.opacity(0.22), radius: 4, y: 2)
        .offset(x: logoSize * 0.0794, y: logoSize * 0.0794)
        .rotationEffect(.degrees(tilt))
        .opacity(MotionCurve.smooth(time, 0.62, 0.807))
    }
    .frame(width: size, height: size)
  }

  private var landing: some View {
    let settle = MotionCurve.smooth(time, 1.197, 1.326) * (1 - MotionCurve.smooth(time, 1.47, 1.81))
    return ZStack {
      Circle()
        .fill(
          RadialGradient(
            colors: [.white.opacity(0.64), .blue.opacity(0.15), .clear],
            center: .center, startRadius: 0, endRadius: 48)
        )
        .frame(width: 96, height: 96)
        .blendMode(.screen)
      RoundedRectangle(cornerRadius: 7)
        .strokeBorder(.white.opacity(0.67), lineWidth: 1.25)
        .frame(width: 30, height: 24)
        .scaleEffect(1 + 0.23 * (1 - settle))
    }
    .opacity(settle)
  }
}
