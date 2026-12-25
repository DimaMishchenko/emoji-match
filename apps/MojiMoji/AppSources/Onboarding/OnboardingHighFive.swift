import CoreImage.CIFilterBuiltins
import SwiftUI

struct OnboardingHighFive: View {
  let motion: OnboardingMotion.Timeline
  let window: CGRect

  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

  private static let handPointSize = 330.0
  private let handImage = renderHand()
  private var time: Double { motion.elapsed }
  private let impact = 1.331
  private var center: CGPoint { CGPoint(x: window.midX, y: window.midY + 35) }
  private var waveRadius: Double {
    128 + 777 * (1 - pow(1 - MotionCurve.progress(time - impact, 0, 0.696), 1.62))
  }

  var body: some View {
    GeometryReader { proxy in
      ZStack(alignment: .topLeading) {
        if time >= impact && time < 1.79 {
          OnboardingBackground()
            .frame(width: window.width, height: window.height)
            .clipShape(.rect(cornerRadius: 22))
            .mask {
              Circle()
                .frame(width: waveRadius * 2, height: waveRadius * 2)
                .offset(y: 35)
            }
            .opacity(1 - MotionCurve.smooth(time, 1.63, 1.79))
            .position(x: window.midX, y: window.midY)
        }
        if !reduceTransparency && time > impact && time < 1.86 {
          Circle()
            .fill(.clear)
            .glassEffect(.clear, in: .circle)
            .frame(width: waveRadius * 2, height: waveRadius * 2)
            .position(center)
            .opacity(1 - MotionCurve.smooth(time, 1.62, 1.86))
        }
        lights(height: proxy.size.height)
        if time < 1.54 {
          ForEach(Self.companions.indices, id: \.self) { index in
            companion(index)
          }
        }
        hand(height: proxy.size.height)
      }
      .frame(width: proxy.size.width, height: proxy.size.height)
    }
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }

  private func hand(height: Double) -> some View {
    let windup = MotionCurve.smooth(time, 0.927, 1.138)
    let reach = MotionCurve.glide(time, 1.13, 1.366)
    let settle = MotionCurve.glide(time, 1.443, 2.163)
    let lift = MotionCurve.progress(time, 0.151, 0.76) - 1
    let raised = 1 + 2.12 * lift * lift * lift + 1.12 * lift * lift
    let angle = handAngle
    let radians = angle * .pi / 180
    let wristX = window.midX - 17 + 111.65 * sin(radians) + (1 - raised) * 24
    let yRest = window.midY + 196
    let wristY = yRest + (height + 168 - yRest) * (1 - raised) + 111.65 * (1 - cos(radians))
    let x = MotionCurve.mix(MotionCurve.mix(wristX, center.x - 14, windup), center.x, reach)
    let y = MotionCurve.mix(MotionCurve.mix(wristY, center.y + 202, windup), center.y - 24, reach)
    let target = motion.handTarget ?? CGPoint(x: window.width / 2 + 175, y: window.height / 2 - 4)
    let result = CGPoint(x: window.minX + target.x, y: window.minY + target.y)
    let pop = exp(-pow((time - 1.355) / 0.059, 2))
    let palm = MotionCurve.mix(319 - 61 * windup, 464 + 42 * pop, reach)
    let size =
      MotionCurve.mix(palm, 70, settle) + 6 * sin(.pi * MotionCurve.progress(time, 2.134, 2.35))
    let position = CGPoint(
      x: MotionCurve.cubic(x, center.x - 29, result.x + 34, result.x, settle),
      y: MotionCurve.cubic(y, center.y + 4, result.y - 71, result.y, settle))
    let scale = size / Self.handPointSize
    return
      handArtwork
      .shadow(color: .black.opacity(0.19), radius: 25, y: 22)
      .scaleEffect(x: scale * (1 + 0.072 * pop), y: scale * (1 - 0.072 * pop))
      .rotationEffect(.degrees(angle))
      .position(position)
  }

  private static var handGlyph: some View {
    Text(verbatim: "👋").font(.system(size: handPointSize)).fixedSize()
  }

  @ViewBuilder private var handArtwork: some View {
    if let handImage { handImage } else { Self.handGlyph }
  }

  private static func renderHand() -> Image? {
    let glyphPixels = 160.0
    let renderer = ImageRenderer(content: handGlyph)
    renderer.scale = glyphPixels / handPointSize
    guard let glyph = renderer.cgImage else { return nil }

    let enlargement = CIFilter.lanczosScaleTransform()
    enlargement.inputImage = CIImage(cgImage: glyph)
    enlargement.scale = 7
    guard let large = enlargement.outputImage else { return nil }

    let outline = CIFilter.colorMatrix()
    outline.inputImage = large.applyingGaussianBlur(sigma: 5)
    outline.aVector = CIVector(x: 0, y: 0, z: 0, w: 5)
    outline.biasVector = CIVector(x: 0, y: 0, z: 0, w: -2)
    guard let result = outline.outputImage?.applyingFilter("CIColorClamp"),
      let image = CIContext().createCGImage(result, from: large.extent)
    else { return nil }
    return Image(decorative: image, scale: renderer.scale * CGFloat(enlargement.scale))
      .interpolation(.high)
  }

  private static let poses: [(time: Double, degrees: Double)] = [
    (0, 17), (0.42, -13), (0.69, 22), (0.905, -8), (1.111, 22), (1.353, 6),
    (1.554, 15), (1.789, -6), (2.043, 7), (2.183, -3), (2.334, 0)
  ]

  private var handAngle: Double {
    for (from, to) in zip(Self.poses, Self.poses.dropFirst()) where time < to.time {
      return MotionCurve.mix(from.degrees, to.degrees, MotionCurve.smooth(time, from.time, to.time))
    }
    return 0
  }

  private static let companions: [(emoji: String, phase: Double, size: Double, tilt: Double)] = [
    ("🚀", -3.442, 85, -9), ("🐱", -2.496, 88, -12), ("❤️", -1.599, 75, 6),
    ("🦋", -0.719, 92, 16), ("🔍", 0.168, 83, 6)
  ]

  private func companion(_ index: Int) -> some View {
    let item = Self.companions[index]
    let pose = orbit(index, at: time)
    return Text(verbatim: item.emoji)
      .font(.system(size: item.size))
      .fixedSize()
      .shadow(color: .white.opacity(0.23), radius: 16)
      .shadow(color: .black.opacity(0.18), radius: 8, y: 6)
      .scaleEffect(pose.scale)
      .rotationEffect(.degrees(pose.rotation))
      .position(pose.center)
      .opacity(pose.opacity)
  }

  private func orbit(
    _ index: Int, at time: TimeInterval
  ) -> (
    center: CGPoint, scale: Double, rotation: Double, opacity: Double
  ) {
    let item = Self.companions[index]
    let delay = 0.038 * Double(Self.companions.count - 1 - index)
    let progress = MotionCurve.progress(time, 0.378 + delay, 0.933 + delay)
    let spread = 1 - pow(1 - progress, 3) * (1 + 1.6 * progress)
    let rise = MotionCurve.glide(time, 1.012, 1.341)
    let phase =
      item.phase - 0.62 * (1 - spread) - 0.273 * (1 - MotionCurve.smooth(time, 0.55, 1.288))
      + 0.166 * MotionCurve.smooth(time, 1.046, 1.483)
    let arcX = -11 + (308 + 18 * rise) * cos(phase)
    let arcY = 93 - 95 * rise + (211 + 78 * rise) * sin(phase) - 21 * cos(phase)
    let drift = sin(.pi * spread)
    let dx = MotionCurve.mix(-29, arcX, spread) - 48 * drift
    let dy = MotionCurve.mix(164, arcY, spread) - 66 * drift
    let hit = time - impact
    let push = MotionCurve.smooth(hit, 0.013, 0.291)
    let heading = atan2(dy, dx) + 0.232 * push
    let distance = hypot(dx, dy)
    let delta = waveRadius - distance - 16
    let radius = distance + (hit > 0 ? 0.5 * (delta + hypot(delta, 41)) : 0)
    let opacity =
      MotionCurve.smooth(progress, 0.018, 0.281)
      * (1 - MotionCurve.smooth(hit, 0.083, index == 2 ? 0.163 : 0.205))
    let scale = (0.31 + 0.69 * spread) * (1 - 0.19 * rise) * (1 - 0.56 * push)
    let rotation =
      item.tilt + (1 - spread) * (-38 + 12.75 * Double(index))
      + 8 * sin(2.48 * time + Double(index) * 1.71) + 17 * push
    let point = CGPoint(x: center.x + radius * cos(heading), y: center.y + radius * sin(heading))
    return (point, scale, rotation, opacity)
  }

  private func trails(_ context: inout GraphicsContext) {
    for index in Self.companions.indices {
      let head = orbit(index, at: time)
      let tail = orbit(index, at: time - 0.128).center
      let length = hypot(head.center.x - tail.x, head.center.y - tail.y)
      guard head.opacity > 0, length > 16 else { continue }
      let path = Path { path in
        path.move(to: tail)
        path.addQuadCurve(to: head.center, control: orbit(index, at: time - 0.064).center)
      }
      let light = GraphicsContext.Shading.linearGradient(
        Gradient(colors: [.clear, .white]), startPoint: tail, endPoint: head.center)
      context.opacity = head.opacity * MotionCurve.smooth(length, 16, 95) * 0.065
      context.stroke(path, with: light, lineWidth: 17)
      context.opacity *= 5
      context.stroke(path, with: light, lineWidth: 1.6)
    }
  }

  private func lights(height: Double) -> some View {
    Canvas { context, _ in
      let glow = MotionCurve.smooth(time, 0, 0.37) * (1 - MotionCurve.smooth(time, 1.12, 1.7))
      let bottom = CGPoint(x: window.midX, y: height + 5)
      context.blendMode = .screen
      if glow > 0 {
        context.opacity = glow
        context.translateBy(x: bottom.x, y: bottom.y)
        context.scaleBy(x: 2, y: 1)
        context.glow(
          at: .zero, radius: 280,
          colors: [.white, .cyan.opacity(0.66), .indigo.opacity(0.32), .clear])
        context.scaleBy(x: 0.5, y: 1)
        context.translateBy(x: -bottom.x, y: -bottom.y)
        for i in 1...34 {
          let phase = (Double(i) * 0.618 + time * 0.35).truncatingRemainder(dividingBy: 1)
          let x = window.midX + sin(Double(i) * 51.1) * (207 + 160 * phase)
          let y = height - phase * 445
          let radius = 1.6 + sin(Double(i))
          context.opacity = glow * sin(phase * .pi) * 0.65
          context.fill(
            Path(ellipseIn: CGRect(x: x, y: y, width: radius, height: radius)), with: .color(.white)
          )
        }
      }
      if time > 0.39 && time < 1.15 { trails(&context) }
      let hit = time - impact
      if hit >= 0 && hit < 0.56 {
        context.opacity = 0.52 * (1 - MotionCurve.smooth(hit, 0.04, 0.36))
        context.glow(at: center, radius: 405, colors: [.white, .white.opacity(0.72), .clear])
        let radius = waveRadius
        let circle = Path(
          ellipseIn: CGRect(
            x: center.x - radius, y: center.y - radius,
            width: radius * 2, height: radius * 2))
        context.opacity = 1 - MotionCurve.smooth(hit, 0.25, 0.56)
        context.glow(
          at: center, radius: radius + 78,
          colors: [
            .clear, .white.opacity(0.16), .cyan.opacity(0.19), .indigo.opacity(0.3),
            .white.opacity(0.74), .cyan.opacity(0.16), .clear
          ], start: max(0, radius - 156))
        context.stroke(circle, with: .color(.white.opacity(0.84)), lineWidth: 1.75)
        let inner = circle.boundingRect.insetBy(dx: 65, dy: 65)
        context.stroke(Path(ellipseIn: inner), with: .color(.white.opacity(0.39)), lineWidth: 1)
        for i in 0..<4 {
          let angle = Double(i) * .pi / 2 + 0.65
          let point = CGPoint(
            x: center.x + (radius - 24) * cos(angle), y: center.y + (radius - 24) * sin(angle))
          let size = sin(.pi * MotionCurve.progress(hit, 0.052, 0.325))
          context.glow(at: point, radius: 25, colors: [.white.opacity(size), .clear])
        }
      }
    }
  }
}

private extension GraphicsContext {
  mutating func glow(at center: CGPoint, radius: Double, colors: [Color], start: Double = 0) {
    fill(
      Path(
        ellipseIn: .init(
          x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius)),
      with: .radialGradient(
        Gradient(colors: colors), center: center, startRadius: start, endRadius: radius))
  }
}
