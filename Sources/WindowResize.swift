import AppKit

struct WindowCorner: OptionSet, CaseIterable {
  let rawValue: Int
  static let left = WindowCorner(rawValue: 1 << 0)
  static let top = WindowCorner(rawValue: 1 << 1)
  static let topLeft: WindowCorner = [.top, .left]
  static let topRight: WindowCorner = [.top]
  static let bottomLeft: WindowCorner = [.left]
  static let bottomRight: WindowCorner = []
  static var allCases: [WindowCorner] { [.topLeft, .topRight, .bottomLeft, .bottomRight] }
}

struct WindowResize {
  static func frame(
    initial: CGRect, start: CGPoint, current: CGPoint, corner: WindowCorner, minSize: CGSize
  ) -> CGRect {
    let dx = current.x - start.x
    let dy = current.y - start.y
    var frame = initial
    if corner.contains(.left) {
      frame.size.width = max(minSize.width, initial.width - dx)
      frame.origin.x = initial.maxX - frame.width
    } else {
      frame.size.width = max(minSize.width, initial.width + dx)
    }
    if corner.contains(.top) {
      frame.size.height = max(minSize.height, initial.height + dy)
    } else {
      frame.size.height = max(minSize.height, initial.height - dy)
      frame.origin.y = initial.maxY - frame.height
    }
    return frame
  }
}

final class ResizeCornerView: NSView {
  let corner: WindowCorner
  private var initialFrame = CGRect.zero
  private var startPoint = CGPoint.zero
  private var tracking: NSTrackingArea?

  init(corner: WindowCorner) {
    self.corner = corner
    super.init(frame: NSRect(x: 0, y: 0, width: 16, height: 16))
  }

  required init?(coder: NSCoder) { nil }

  override var acceptsFirstResponder: Bool { false }
  override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

  override func updateTrackingAreas() {
    super.updateTrackingAreas()
    if let tracking { removeTrackingArea(tracking) }
    let area = NSTrackingArea(
      rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
    addTrackingArea(area)
    tracking = area
  }

  override func mouseEntered(with event: NSEvent) {
    NSCursor.crosshair.set()
  }

  override func mouseExited(with event: NSEvent) {
    NSCursor.arrow.set()
  }

  override func mouseDown(with event: NSEvent) {
    guard let window else { return }
    initialFrame = window.frame
    startPoint = window.convertPoint(toScreen: event.locationInWindow)
  }

  override func mouseDragged(with event: NSEvent) {
    guard let window else { return }
    window.setFrame(
      WindowResize.frame(
        initial: initialFrame, start: startPoint,
        current: window.convertPoint(toScreen: event.locationInWindow), corner: corner,
        minSize: window.contentMinSize),
      display: true)
  }

}
