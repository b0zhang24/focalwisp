import CoreGraphics
import Foundation

struct OrbPlacement: Codable, Equatable {
  let screenID: String
  let x: CGFloat
  let y: CGFloat

  init(origin: CGPoint, size: CGSize, bounds: CGRect, screenID: String) {
    self.screenID = screenID
    let travelX = bounds.width - size.width
    let travelY = bounds.height - size.height
    x = travelX > 0 ? min(1, max(0, (origin.x - bounds.minX) / travelX)) : 0
    y = travelY > 0 ? min(1, max(0, (origin.y - bounds.minY) / travelY)) : 0
  }

  func origin(size: CGSize, in bounds: CGRect) -> CGPoint {
    CGPoint(
      x: bounds.minX + min(1, max(0, x)) * max(0, bounds.width - size.width),
      y: bounds.minY + min(1, max(0, y)) * max(0, bounds.height - size.height))
  }

  static func legacyOrigin(corner: String, size: CGSize, in bounds: CGRect) -> CGPoint {
    CGPoint(
      x: corner.hasSuffix("l") ? bounds.minX + 5 : bounds.maxX - size.width - 5,
      y: corner.hasPrefix("t") ? bounds.maxY - size.height - 5 : bounds.minY + 5)
  }

  static func panelFrame(near orb: CGRect, size: CGSize, in visibleFrame: CGRect) -> CGRect {
    let area = panelArea(in: visibleFrame)
    let width = min(size.width, area.width)
    let height = min(size.height, area.height)
    let gap: CGFloat = 7
    let left = orb.minX - area.minX
    let right = area.maxX - orb.maxX
    let above = area.maxY - orb.maxY
    let below = orb.minY - area.minY
    var x = orb.midX - width / 2
    var y = orb.midY - height / 2
    if max(left, right) >= width + gap {
      x = right >= left ? orb.maxX + gap : orb.minX - gap - width
    } else {
      y = above >= below ? orb.maxY + gap : orb.minY - gap - height
    }
    return clampedPanel(x: x, y: y, width: width, height: height, in: area)
  }

  static func panelFrame(below anchor: CGRect, size: CGSize, in visibleFrame: CGRect) -> CGRect {
    let area = panelArea(in: visibleFrame)
    let width = min(size.width, area.width)
    let height = min(size.height, area.height)
    return clampedPanel(
      x: anchor.midX - width / 2, y: anchor.minY - height - 7,
      width: width, height: height, in: area)
  }

  static func panelFrame(at origin: CGPoint, size: CGSize, in visibleFrame: CGRect) -> CGRect {
    let area = panelArea(in: visibleFrame)
    return clampedPanel(
      x: origin.x, y: origin.y, width: min(size.width, area.width),
      height: min(size.height, area.height), in: area)
  }

  private static func panelArea(in visibleFrame: CGRect) -> CGRect {
    let inset = min(8, visibleFrame.width / 4, visibleFrame.height / 4)
    return visibleFrame.insetBy(dx: inset, dy: inset)
  }

  private static func clampedPanel(
    x: CGFloat, y: CGFloat, width: CGFloat, height: CGFloat, in area: CGRect
  ) -> CGRect {
    CGRect(
      x: min(max(x, area.minX), area.maxX - width),
      y: min(max(y, area.minY), area.maxY - height), width: width, height: height)
  }
}
