import AppKit
import SwiftUI

@MainActor final class OrbMotion: ObservableObject {
  @Published var scale = CGSize(width: 1, height: 1)
  @Published var tilt: Double = 0
  @Published var contact: Double = 0
  @Published var visibility: Double = 1
  @Published var hoverOffset = CGSize.zero
  @Published var pressOffset = CGSize.zero
  @Published var dragVector = CGSize.zero
  @Published private(set) var wobbleEnergy: Double = 0
  @Published private(set) var wobbleAngle: Double = 0
  @Published private(set) var wobbleStart: TimeInterval = 0
  @Published private(set) var rippleOrigin = UnitPoint(x: 0.5, y: 0.5)
  @Published private(set) var rippleStart: TimeInterval = 0
  @Published private(set) var rippleStrength: Double = 0
  @Published private(set) var isInteracting = false
  var reflectionInterval: TimeInterval { isInteracting ? 1.0 / 60 : 1.0 / 6 }
  private var hovered = false
  private var pressed = false
  private var idleTask: Task<Void, Never>?
  private var reboundTask: Task<Void, Never>?
  private let reduceMotion: () -> Bool

  init(
    reduceMotion: @escaping () -> Bool = {
      NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }
  ) {
    self.reduceMotion = reduceMotion
  }

  func currentWobble(at date: Date) -> (energy: Double, phase: Double) {
    guard !reduceMotion(), wobbleEnergy > 0.001 else { return (0, 0) }
    let elapsed = max(0, date.timeIntervalSinceReferenceDate - wobbleStart)
    guard elapsed < 1.15 else { return (0, 0) }
    let energy = wobbleEnergy * exp(-4.3 * elapsed)
    let phase = elapsed * .pi * 2.0 * 3.1
    return (energy, phase)
  }

  func currentRipple(at date: Date) -> (progress: Double, strength: Double) {
    guard !reduceMotion(), rippleStrength > 0.001 else { return (1, 0) }
    let elapsed = max(0, date.timeIntervalSinceReferenceDate - rippleStart)
    let duration = 0.52
    guard elapsed < duration else { return (1, 0) }
    return (elapsed / duration, rippleStrength)
  }

  private func triggerWobble(energy: Double, angle: Double = 0) {
    guard !reduceMotion() else { return }
    wobbleEnergy = min(1.35, max(0, energy))
    wobbleAngle = angle
    wobbleStart = Date.timeIntervalSinceReferenceDate
  }

  private func triggerRipple(at point: CGSize = .zero, strength: Double = 1.0) {
    guard !reduceMotion() else { return }
    rippleOrigin = UnitPoint(
      x: min(0.82, max(0.18, 0.5 + Double(point.width) * 0.34)),
      y: min(0.82, max(0.18, 0.5 + Double(point.height) * 0.34)))
    rippleStrength = min(1.2, max(0, strength))
    rippleStart = Date.timeIntervalSinceReferenceDate
  }

  func press(at point: CGSize = .zero) {
    pressed = true
    resumeReflection()
    reboundTask?.cancel()
    let clamped = CGSize(
      width: min(1, max(-1, point.width)),
      height: min(1, max(-1, point.height)))
    let angle = hypot(Double(clamped.width), Double(clamped.height)) > 0.08
      ? atan2(Double(clamped.height), Double(clamped.width))
      : 0
    triggerRipple(at: clamped, strength: 1.0)
    triggerWobble(energy: 0.42, angle: angle)
    withAnimation(
      reduceMotion() ? .easeOut(duration: 0.08) : .spring(response: 0.14, dampingFraction: 0.58)
    ) {
      contact = 1
      pressOffset = reduceMotion() ? .zero : clamped
      scale = reduceMotion() ? CGSize(width: 1, height: 1) : CGSize(width: 1.08, height: 0.89)
      tilt = reduceMotion() ? 0 : Double(clamped.width * 2.5)
    }
  }

  func drag(_ delta: CGSize) {
    guard !reduceMotion() else { return }
    let dx = min(1, max(-1, delta.width / 26))
    let dy = min(1, max(-1, delta.height / 26))
    withAnimation(.interactiveSpring(response: 0.15, dampingFraction: 0.68)) {
      dragVector = CGSize(width: dx, height: -dy)
      scale = CGSize(
        width: 1 + abs(dx) * 0.085 - abs(dy) * 0.025,
        height: 1 + abs(dy) * 0.085 - abs(dx) * 0.025)
      tilt = Double(dx * 4)
    }
  }

  func release(clicked: Bool = false) {
    let wasDragged = hypot(Double(dragVector.width), Double(dragVector.height)) > 0.08
    let releaseAngle = wasDragged
      ? atan2(Double(dragVector.height), Double(dragVector.width))
      : 0
    pressed = false
    resumeReflection()
    reboundTask?.cancel()
    if !reduceMotion() {
      triggerWobble(energy: wasDragged ? 1.15 : (clicked ? 1.05 : 0.85), angle: releaseAngle)
      if clicked || wasDragged {
        triggerRipple(at: pressOffset, strength: clicked ? 1.1 : 0.72)
      }
    }
    withAnimation(
      reduceMotion() ? .easeOut(duration: 0.1) : .spring(response: 0.40, dampingFraction: 0.36)
    ) {
      scale = CGSize(width: 1, height: 1)
      tilt = 0
      contact = 0
      pressOffset = .zero
      dragVector = .zero
    }
    scheduleIdle()
  }

  func setHovered(_ value: Bool) {
    hovered = value
    if value {
      resumeReflection()
    } else {
      withAnimation(.spring(response: 0.32, dampingFraction: 0.62)) {
        hoverOffset = .zero
      }
      scheduleIdle()
    }
  }

  func setHoverPoint(_ point: CGSize) {
    guard hovered, !reduceMotion() else { return }
    resumeReflection()
    let clamped = CGSize(
      width: min(1, max(-1, point.width)),
      height: min(1, max(-1, point.height)))
    withAnimation(.interactiveSpring(response: 0.22, dampingFraction: 0.66)) {
      hoverOffset = clamped
    }
  }

  private func resumeReflection() {
    idleTask?.cancel()
    isInteracting = true
  }

  private func scheduleIdle() {
    guard !hovered, !pressed else { return }
    idleTask?.cancel()
    idleTask = Task { [weak self] in
      try? await Task.sleep(nanoseconds: 650_000_000)
      guard !Task.isCancelled, let self, !self.hovered, !self.pressed else { return }
      self.isInteracting = false
      self.idleTask = nil
    }
  }

  func rebound() {
    guard !reduceMotion() else {
      release()
      return
    }
    reboundTask?.cancel()
    resumeReflection()
    triggerWobble(energy: 1.25, angle: .pi / 2)
    triggerRipple(at: .zero, strength: 0.95)
    scale = CGSize(width: 0.93, height: 1.08)
    reboundTask = Task { [weak self] in
      try? await Task.sleep(nanoseconds: 16_000_000)
      guard !Task.isCancelled else { return }
      self?.release()
    }
  }
}

@MainActor final class QuickMotion: ObservableObject {
  @Published var expanded = false
  var anchor = UnitPoint.center

  func anchor(at source: CGRect, panel: CGRect) {
    guard panel.width > 0, panel.height > 0 else {
      anchor = .center
      return
    }
    anchor = UnitPoint(
      x: min(1, max(0, (source.midX - panel.minX) / panel.width)),
      y: 1 - min(1, max(0, (source.midY - panel.minY) / panel.height)))
  }
}

struct LiquidPanel<Content: View>: View {
  @ObservedObject var motion: QuickMotion
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  let content: Content

  var body: some View {
    content
      .scaleEffect(reduceMotion || motion.expanded ? 1 : 0.88, anchor: motion.anchor)
      .opacity(motion.expanded ? 1 : 0)
  }
}
