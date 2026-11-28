import SwiftUI

struct DropletShape: InsettableShape {
  var wobblePhase: Double = 0
  var wobbleEnergy: Double = 0
  var wobbleAngle: Double = 0
  var squish: Double = 0
  var lean: CGSize = .zero
  var drag: CGSize = .zero
  var idlePhase: Double = 0
  var insetAmount: CGFloat = 0

  func inset(by amount: CGFloat) -> DropletShape {
    var copy = self
    copy.insetAmount += amount
    return copy
  }

  func path(in rect: CGRect) -> Path {
    let insetRect = rect.insetBy(dx: insetAmount, dy: insetAmount)
    let rx = max(1, insetRect.width / 2)
    let ry = max(1, insetRect.height / 2)
    let cx = insetRect.midX
    let cy = insetRect.midY
    let steps = 72

    // Round plump water bead at rest; deforms softly on hover, press, drag, and rebound.
    let spreadX = 1.0 + squish * 0.095
    let spreadY = 1.0 - squish * 0.085

    let dragMag = min(1.0, hypot(Double(drag.width), Double(drag.height)))
    let dragAng = atan2(Double(drag.height), Double(drag.width))
    let leanMag = min(1.0, hypot(Double(lean.width), Double(lean.height)))
    let leanAng = atan2(Double(lean.height), Double(lean.width))

    let mode2 = wobbleEnergy * 0.088 * cos(wobblePhase)
    let mode3 = wobbleEnergy * 0.036 * sin(wobblePhase * 1.43)

    var points: [CGPoint] = []
    points.reserveCapacity(steps)
    for i in 0..<steps {
      let theta = (Double(i) / Double(steps)) * (.pi * 2.0)
      let ct = cos(theta)
      let st = sin(theta)

      var r = 1.0

      if wobbleEnergy > 0.001 {
        let rel = theta - wobbleAngle
        r += mode2 * cos(2.0 * rel) + mode3 * sin(3.0 * rel)
      }

      if leanMag > 0.001 {
        let diff = theta - leanAng
        let hoverPull = (1.0 - squish) * 0.045 * leanMag * cos(diff)
        let pressYield = squish * 0.055 * leanMag * (-cos(diff) + 0.45 * cos(2.0 * diff))
        r += hoverPull + pressYield
      }

      if dragMag > 0.001 {
        let diff = theta - dragAng
        r += dragMag * (0.075 * cos(2.0 * diff) - 0.035 * cos(diff))
      }

      let x = cx + CGFloat(ct * r * spreadX) * rx
      let y = cy + CGFloat(st * r * spreadY) * ry + CGFloat(squish * 1.4)
      points.append(CGPoint(x: x, y: y))
    }

    var path = Path()
    guard points.count >= 3 else { return path }
    let firstMid = CGPoint(
      x: (points[points.count - 1].x + points[0].x) / 2,
      y: (points[points.count - 1].y + points[0].y) / 2)
    path.move(to: firstMid)
    for i in 0..<points.count {
      let current = points[i]
      let next = points[(i + 1) % points.count]
      let mid = CGPoint(x: (current.x + next.x) / 2, y: (current.y + next.y) / 2)
      path.addQuadCurve(to: mid, control: current)
    }
    path.closeSubpath()
    return path
  }
}

struct Orb: View {
  @ObservedObject var store: Store
  @ObservedObject var motion: OrbMotion
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
  @Environment(\.colorScheme) private var colorScheme
  @State private var visible = true
  @State private var hovered = false

  private var glassTint: Color {
    colorScheme == .dark
      ? Color(red: 0.12, green: 0.34, blue: 0.48).opacity(0.10)
      : Color(red: 0.45, green: 0.78, blue: 0.96).opacity(0.08)
  }

  @ViewBuilder private func lens(in shape: DropletShape) -> some View {
    if reduceTransparency {
      shape.fill(
        colorScheme == .dark
          ? Color(red: 0.12, green: 0.17, blue: 0.23)
          : Color(red: 0.91, green: 0.95, blue: 0.99))
    } else {
      #if FOCALWISP_LIQUID_GLASS
        if #available(macOS 26.0, *) {
          shape.fill(.clear).glassEffect(.clear.tint(glassTint), in: shape)
        } else {
          shape.fill(.ultraThinMaterial)
        }
      #else
        shape.fill(.ultraThinMaterial)
      #endif
    }
  }

  private var dropletStops: [Gradient.Stop] {
    if colorScheme == .dark {
      return [
        .init(color: Color(red: 0.72, green: 0.90, blue: 1.0).opacity(0.24 + motion.contact * 0.10), location: 0),
        .init(color: Color(red: 0.12, green: 0.21, blue: 0.30).opacity(0.56), location: 0.36),
        .init(color: Color(red: 0.07, green: 0.14, blue: 0.22).opacity(0.72), location: 0.74),
        .init(color: Color(red: 0.04, green: 0.07, blue: 0.12).opacity(0.84), location: 1),
      ]
    }
    return [
      .init(color: Color.white.opacity(0.54 + motion.contact * 0.14), location: 0),
      .init(color: Color(red: 0.86, green: 0.93, blue: 0.99).opacity(0.46), location: 0.38),
      .init(color: Color(red: 0.68, green: 0.82, blue: 0.94).opacity(0.42), location: 0.76),
      .init(color: Color(red: 0.42, green: 0.56, blue: 0.71).opacity(0.38), location: 1),
    ]
  }

  var body: some View {
    let activeLean = motion.contact > 0.01 ? motion.pressOffset : motion.hoverOffset
    ZStack(alignment: .topTrailing) {
      TimelineView(
        .animation(minimumInterval: motion.reflectionInterval, paused: reduceMotion || !visible)
      ) { time in
        let date = time.date
        let wobble = motion.currentWobble(at: date)
        let ripple = motion.currentRipple(at: date)
        let idlePhase =
          reduceMotion
          ? 0
          : date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 14) * .pi * 2 / 14
        let reflectionPhase =
          reduceMotion
          ? 0
          : date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 18) * .pi * 2 / 18
        let droplet = DropletShape(
          wobblePhase: wobble.phase,
          wobbleEnergy: wobble.energy,
          wobbleAngle: motion.wobbleAngle,
          squish: reduceMotion ? 0 : motion.contact,
          lean: reduceMotion ? .zero : activeLean,
          drag: reduceMotion ? .zero : motion.dragVector,
          idlePhase: idlePhase)

        ZStack {
          Ellipse()
            .fill(Color.black.opacity(colorScheme == .dark ? 0.34 : 0.22 + motion.contact * 0.06))
            .frame(width: 40 + motion.contact * 7, height: 11 + motion.contact * 2.5)
            .blur(radius: 4.5)
            .offset(y: 22 + motion.contact * 1.2)
          Ellipse()
            .fill(
              RadialGradient(
                colors: [
                  (colorScheme == .dark
                    ? Color(red: 0.42, green: 0.82, blue: 1.0).opacity(0.28 + motion.contact * 0.16)
                    : Color.white.opacity(0.75)),
                  .clear,
                ],
                center: .center, startRadius: 0, endRadius: 14))
            .frame(width: 24 + motion.contact * 5, height: 6.5)
            .blur(radius: 1.8)
            .offset(y: 22.5 + motion.contact * 0.8)

          ZStack {
            lens(in: droplet)

            droplet.fill(
              RadialGradient(
                stops: dropletStops,
                center: UnitPoint(
                  x: 0.34 - Double(activeLean.width) * 0.08,
                  y: 0.22 - Double(activeLean.height) * 0.06),
                startRadius: 1, endRadius: 46))

            droplet
              .stroke(
                LinearGradient(
                  stops: colorScheme == .dark
                    ? [
                      .init(color: Color.black.opacity(0.45), location: 0),
                      .init(color: Color(red: 0.12, green: 0.30, blue: 0.44).opacity(0.26), location: 0.55),
                      .init(color: Color(red: 0.56, green: 0.88, blue: 1.0).opacity(0.42), location: 1),
                    ]
                    : [
                      .init(color: Color(red: 0.28, green: 0.42, blue: 0.58).opacity(0.32), location: 0),
                      .init(color: Color(red: 0.44, green: 0.62, blue: 0.78).opacity(0.18), location: 0.52),
                      .init(color: Color.white.opacity(0.88), location: 1),
                    ],
                  startPoint: .top, endPoint: .bottom),
                lineWidth: 3.4)
              .blur(radius: 1.5)
              .clipShape(droplet)

            WaterSurfaceCanvas(
              phase: reflectionPhase,
              wobbleEnergy: wobble.energy,
              wobblePhase: wobble.phase,
              contact: motion.contact,
              hovered: hovered,
              lean: reduceMotion ? .zero : activeLean,
              tilt: reduceMotion ? 0 : motion.tilt,
              rippleOrigin: motion.rippleOrigin,
              rippleProgress: ripple.progress,
              rippleStrength: ripple.strength,
              isDark: colorScheme == .dark
            )
            .clipShape(droplet)

            // Keep the outline visible against pure white backgrounds.
            droplet.strokeBorder(
              LinearGradient(
                colors: colorScheme == .dark
                  ? [
                    Color.white.opacity(0.28),
                    Color.black.opacity(0.34),
                    Color(red: 0.55, green: 0.88, blue: 1.0).opacity(0.34),
                  ]
                  : [
                    Color.black.opacity(0.16),
                    Color.black.opacity(0.12),
                    Color.black.opacity(0.20),
                  ],
                startPoint: .topLeading, endPoint: .bottomTrailing),
              lineWidth: 0.75)

            FocalWispMark()
              .frame(width: 22, height: 22)
              .opacity(colorScheme == .dark ? 0.92 : 0.88)
              .scaleEffect(reduceMotion ? 1 : 1.0 - motion.contact * 0.055)
              .shadow(
                color: colorScheme == .dark ? .black.opacity(0.38) : .white.opacity(0.65),
                radius: 1.2, y: colorScheme == .dark ? 0.6 : -0.5)
              .offset(
                x: reduceMotion ? 0 : activeLean.width * 1.4,
                y: 1.0 + (reduceMotion ? 0 : activeLean.height * 1.2 + motion.contact * 1.0))

            if store.waiting > 0 {
              droplet
                .strokeBorder(Palette.amber.opacity(0.88), lineWidth: 1.7)
                .mask(
                  LinearGradient(
                    stops: [
                      .init(color: .clear, location: 0),
                      .init(color: .clear, location: 0.45),
                      .init(color: .white, location: 1),
                    ],
                    startPoint: .topLeading, endPoint: .bottomTrailing))
            }
          }
          .frame(width: 52, height: 52)
        }
      }
      .scaleEffect(
        x: reduceMotion ? 1 : motion.scale.width, y: reduceMotion ? 1 : motion.scale.height)
      .rotationEffect(.degrees(reduceMotion ? 0 : motion.tilt))
      .frame(width: 64, height: 64)
      .padding([.top, .trailing], 4)

      if store.waiting > 0 {
        OrbBadge(count: store.waiting, color: .orange, foreground: .black.opacity(0.85))
      } else if store.runningCount > 0 {
        OrbBadge(count: store.runningCount, color: Palette.blueBadge)
      }
    }
    .frame(width: 72, height: 72)
    .overlay(alignment: .bottomTrailing) {
      if store.unreadCompletions > 0 {
        OrbBadge(count: store.unreadCompletions, color: Palette.greenBadge)
      }
    }
    .opacity(motion.visibility)
    .onHover { hovered = $0 }
    .help(store.orbDescription)
    .onReceive(
      NotificationCenter.default.publisher(for: NSWindow.didChangeOcclusionStateNotification)
    ) { notice in
      guard let window = notice.object as? NSWindow, window.identifier?.rawValue == "FocalWispOrb"
      else { return }
      visible = window.occlusionState.contains(.visible)
      if !visible {
        hovered = false
        motion.setHovered(false)
      }
    }
  }
}

private struct OrbBadge: View {
  let count: Int
  let color: Color
  var foreground: Color = .white
  var body: some View {
    Text(count > 99 ? "99+" : "\(count)")
      .font(.system(size: 11, weight: .bold, design: .rounded)).foregroundStyle(foreground)
      .padding(.horizontal, 5).frame(minWidth: 19, minHeight: 19)
      .background(color, in: Capsule())
      .overlay(Capsule().strokeBorder(Palette.base, lineWidth: 1.5))
  }
}

private struct WaterSurfaceCanvas: View {
  let phase: Double
  let wobbleEnergy: Double
  let wobblePhase: Double
  let contact: Double
  let hovered: Bool
  let lean: CGSize
  let tilt: Double
  let rippleOrigin: UnitPoint
  let rippleProgress: Double
  let rippleStrength: Double
  let isDark: Bool

  var body: some View {
    Canvas { context, size in
      let w = size.width
      let h = size.height
      let shiftX = -Double(lean.width) * 2.2 + tilt * 0.22
      let shiftY = -Double(lean.height) * 1.8
      let jiggle = wobbleEnergy * sin(wobblePhase) * 2.0

      var caustic = Path()
      caustic.move(to: CGPoint(x: w * 0.16, y: h * 0.72 + jiggle * 0.3))
      caustic.addCurve(
        to: CGPoint(x: w * 0.84, y: h * 0.70 - jiggle * 0.3),
        control1: CGPoint(x: w * 0.32, y: h * 0.96),
        control2: CGPoint(x: w * 0.68, y: h * 0.96))
      context.drawLayer { layer in
        layer.addFilter(.blur(radius: 3.0))
        layer.stroke(
          caustic,
          with: .color(
            isDark
              ? Color(red: 0.48, green: 0.88, blue: 1.0).opacity(0.46 + contact * 0.24)
              : Color.white.opacity(0.88 + contact * 0.10)),
          style: StrokeStyle(lineWidth: 5.5 + contact * 2.2, lineCap: .round))
      }
      context.drawLayer { layer in
        layer.addFilter(.blur(radius: 1.0))
        layer.stroke(
          caustic,
          with: .linearGradient(
            Gradient(colors: [
              .clear,
              .white.opacity(isDark ? 0.58 + contact * 0.24 : 0.92),
              .clear,
            ]),
            startPoint: CGPoint(x: w * 0.14, y: h * 0.78),
            endPoint: CGPoint(x: w * 0.86, y: h * 0.78)),
          style: StrokeStyle(lineWidth: 1.8 + contact * 0.8, lineCap: .round))
      }

      let dx = sin(phase) * (1.6 + wobbleEnergy * 2.2) + shiftX * 0.35
      let dy = cos(phase) * (1.2 + wobbleEnergy * 1.6) + shiftY * 0.35
      var ribbon = Path()
      ribbon.move(to: CGPoint(x: w * 0.18 + dx, y: h * 0.66 + dy))
      ribbon.addCurve(
        to: CGPoint(x: w * 0.82 + dx, y: h * 0.56 + dy),
        control1: CGPoint(x: w * 0.34, y: h * 0.86 + dy),
        control2: CGPoint(x: w * 0.74, y: h * 0.76 - dy * 0.5))
      context.drawLayer { light in
        light.addFilter(.blur(radius: 2.2))
        light.stroke(
          ribbon,
          with: .color(Color.cyan.opacity(isDark ? 0.26 : 0.18)),
          lineWidth: 3.2)
      }
      context.stroke(
        ribbon,
        with: .linearGradient(
          Gradient(colors: [.clear, .white.opacity(isDark ? 0.42 : 0.60), .clear]),
          startPoint: CGPoint(x: w * 0.14, y: h * 0.76),
          endPoint: CGPoint(x: w * 0.86, y: h * 0.54)),
        lineWidth: 0.75)

      if rippleStrength > 0.001 && rippleProgress < 1.0 {
        let p = rippleProgress
        let easeOut = 1.0 - pow(1.0 - p, 2.2)
        let fade = pow(1.0 - p, 1.55) * rippleStrength
        let center = CGPoint(x: w * rippleOrigin.x, y: h * rippleOrigin.y)
        let radius = 3.0 + easeOut * w * 0.62
        let waveRect = CGRect(
          x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        context.drawLayer { layer in
          layer.addFilter(.blur(radius: 0.9))
          layer.stroke(
            Path(ellipseIn: waveRect),
            with: .color(
              (isDark ? Color(red: 0.72, green: 0.94, blue: 1.0) : Color.white)
                .opacity(0.68 * fade)),
            lineWidth: max(0.6, 2.4 * (1.0 - p * 0.55)))
        }
        if p > 0.12 {
          let innerR = max(1.0, radius * 0.64)
          let innerRect = CGRect(
            x: center.x - innerR, y: center.y - innerR, width: innerR * 2, height: innerR * 2)
          context.stroke(
            Path(ellipseIn: innerRect),
            with: .color(Color.white.opacity(0.36 * fade)),
            lineWidth: 0.9)
        }
      }

      var glint = Path()
      let gx = w * 0.25 + shiftX * 0.55
      let gy = h * 0.24 + shiftY * 0.55 + contact * 1.1
      glint.move(to: CGPoint(x: gx - 3.5, y: gy + 5.2))
      glint.addCurve(
        to: CGPoint(x: gx + 9.2 + contact * 1.4, y: gy - 4.2),
        control1: CGPoint(x: gx - 2.6, y: gy - 1.2),
        control2: CGPoint(x: gx + 3.2, y: gy - 5.2))
      context.drawLayer { layer in
        layer.addFilter(.blur(radius: 2.8))
        layer.stroke(
          glint,
          with: .color(Color.white.opacity(isDark ? 0.30 : 0.48)),
          style: StrokeStyle(lineWidth: 7.5, lineCap: .round))
      }
      context.drawLayer { layer in
        layer.addFilter(.blur(radius: 0.45))
        layer.stroke(
          glint,
          with: .color(Color.white.opacity(hovered || contact > 0 ? 0.96 : 0.86)),
          style: StrokeStyle(lineWidth: 2.8 + contact * 0.4, lineCap: .round))
      }

      let dotRect = CGRect(
        x: gx - 5.8 + shiftX * 0.2,
        y: gy + 8.6 + shiftY * 0.2,
        width: 3.4,
        height: 2.4)
      context.fill(
        Path(ellipseIn: dotRect),
        with: .color(Color.white.opacity(hovered ? 0.88 : 0.72)))
    }.accessibilityHidden(true)
  }
}
