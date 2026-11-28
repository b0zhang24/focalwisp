import AppKit
import SwiftUI

final class WindowDragView: NSView {
  var onDrop: (CGRect) -> Void = { _ in }
  var excludedRects: [CGRect] = []
  private var grabOffset: CGPoint?
  private var dragged = false

  override var isFlipped: Bool { true }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

  override func hitTest(_ point: NSPoint) -> NSView? { nil }

  func canDrag(at point: NSPoint) -> Bool {
    bounds.contains(point) && !excludedRects.contains(where: { $0.contains(point) })
  }

  func handle(_ event: NSEvent) -> Bool {
    switch event.type {
    case .leftMouseDown:
      guard canDrag(at: convert(event.locationInWindow, from: nil)) else { return false }
      mouseDown(with: event)
    case .leftMouseDragged:
      guard grabOffset != nil else { return false }
      mouseDragged(with: event)
    case .leftMouseUp:
      guard grabOffset != nil else { return false }
      mouseUp(with: event)
    default: return false
    }
    return true
  }

  override func mouseDown(with event: NSEvent) {
    grabOffset = event.locationInWindow
    dragged = false
  }

  override func mouseDragged(with event: NSEvent) {
    guard let window, let grabOffset else { return }
    let point = window.convertPoint(toScreen: event.locationInWindow)
    window.setFrameOrigin(CGPoint(x: point.x - grabOffset.x, y: point.y - grabOffset.y))
    dragged = true
  }

  override func mouseUp(with event: NSEvent) {
    if dragged, let window { onDrop(window.frame) }
    grabOffset = nil
    dragged = false
  }
}

struct WindowDragArea: NSViewRepresentable {
  var excludedRects: [CGRect] = []
  var onDrop: (CGRect) -> Void = { _ in }

  func makeNSView(context: Context) -> WindowDragView { WindowDragView() }

  func updateNSView(_ view: WindowDragView, context: Context) {
    view.onDrop = onDrop
    view.excludedRects = excludedRects
    view.toolTip = L10n.text("拖动面板")
  }
}

private struct WindowDragExclusions: PreferenceKey {
  static var defaultValue: [Anchor<CGRect>] { [] }
  static func reduce(value: inout [Anchor<CGRect>], nextValue: () -> [Anchor<CGRect>]) {
    value.append(contentsOf: nextValue())
  }
}

extension View {
  func windowDragExcluded() -> some View {
    anchorPreference(key: WindowDragExclusions.self, value: .bounds) { [$0] }
  }

  func windowDraggable(onDrop: @escaping (CGRect) -> Void = { _ in }) -> some View {
    backgroundPreferenceValue(WindowDragExclusions.self) { anchors in
      GeometryReader { geometry in
        WindowDragArea(excludedRects: anchors.map { geometry[$0] }, onDrop: onDrop)
          .accessibilityHidden(true)
      }
    }
  }
}

private struct WindowResizeHandle: NSViewRepresentable {
  let corner: WindowCorner
  func makeNSView(context: Context) -> ResizeCornerView { ResizeCornerView(corner: corner) }
  func updateNSView(_ view: ResizeCornerView, context: Context) {}
}

struct WindowResizeHandles: View {
  var body: some View {
    GeometryReader { geometry in
      ForEach(WindowCorner.allCases, id: \.rawValue) { corner in
        WindowResizeHandle(corner: corner)
          .frame(width: 16, height: 16)
          .windowDragExcluded()
          .position(
            x: corner.contains(.left) ? 8 : geometry.size.width - 8,
            y: corner.contains(.top) ? 8 : geometry.size.height - 8)
          .accessibilityHidden(true)
      }
    }
  }
}

extension NSView {
  func firstSubview<T: NSView>(of type: T.Type) -> T? {
    if isHidden { return nil }
    if let match = self as? T { return match }
    return subviews.lazy.compactMap { $0.firstSubview(of: type) }.first
  }
}
