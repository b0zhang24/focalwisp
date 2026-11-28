import CoreGraphics
import Foundation

@main
struct OrbPlacementTests {
  static func main() throws {
    let bounds = CGRect(x: -1680, y: 45, width: 1680, height: 1005)
    let orb = CGSize(width: 62, height: 62)
    let panel = CGSize(width: 380, height: 420)
    for point in [CGPoint(x: -1350, y: 170), CGPoint(x: -840, y: 520), CGPoint(x: -90, y: 960)] {
      let placement = OrbPlacement(origin: point, size: orb, bounds: bounds, screenID: "external")
      let saved = try JSONEncoder().encode(placement)
      let restored = try JSONDecoder().decode(OrbPlacement.self, from: saved)
      let origin = restored.origin(size: orb, in: bounds)
      precondition(abs(origin.x - point.x) < 0.001 && abs(origin.y - point.y) < 0.001)
      let ball = CGRect(origin: origin, size: orb)
      let quick = OrbPlacement.panelFrame(near: ball, size: panel, in: bounds)
      precondition(bounds.contains(quick) && !ball.intersects(quick))
    }
    let edge = OrbPlacement(
      origin: CGPoint(x: 20, y: -300), size: orb, bounds: bounds, screenID: "external")
    precondition(edge.origin(size: orb, in: bounds) == CGPoint(x: -62, y: 45))
    let changed = CGRect(x: 0, y: 30, width: 800, height: 600)
    precondition(edge.origin(size: orb, in: changed) == CGPoint(x: 738, y: 30))
    let legacy = OrbPlacement.legacyOrigin(corner: "tl", size: orb, in: changed)
    precondition(legacy == CGPoint(x: 5, y: 563))
    for y in [CGFloat(30), CGFloat(560)] {
      let ball = CGRect(origin: CGPoint(x: 365, y: y), size: orb)
      let quick = OrbPlacement.panelFrame(near: ball, size: panel, in: changed)
      precondition(changed.contains(quick) && !ball.intersects(quick))
    }
    for x in [bounds.minX - 20, bounds.midX, bounds.maxX - 2] {
      let anchor = CGRect(x: x, y: bounds.maxY, width: 22, height: 22)
      let quick = OrbPlacement.panelFrame(below: anchor, size: panel, in: bounds)
      precondition(bounds.contains(quick) && quick.maxY <= anchor.minY)
    }
    let tiny = CGRect(x: 0, y: 0, width: 300, height: 360)
    let moved = OrbPlacement.panelFrame(at: CGPoint(x: -4000, y: 4000), size: panel, in: bounds)
    precondition(bounds.contains(moved) && moved.width == panel.width && moved.height == panel.height)
    precondition(tiny.contains(OrbPlacement.panelFrame(at: .zero, size: panel, in: tiny)))
    precondition(
      tiny.contains(
        OrbPlacement.panelFrame(near: CGRect(origin: .zero, size: orb), size: panel, in: tiny)))
    let statusAnchor = CGRect(x: 280, y: tiny.maxY, width: 22, height: 22)
    precondition(
      tiny.contains(OrbPlacement.panelFrame(below: statusAnchor, size: panel, in: tiny)))
  }
}
