import CoreGraphics
import Foundation

@main
struct WindowResizeTests {
  static let initial = CGRect(x: 100, y: 100, width: 380, height: 420)
  static let minimum = CGSize(width: 340, height: 320)

  static func main() {
    check(
      corner: .bottomRight, start: CGPoint(x: 480, y: 100),
      current: CGPoint(x: 530, y: 50), expected: CGRect(x: 100, y: 50, width: 430, height: 470))
    check(
      corner: .topRight, start: CGPoint(x: 480, y: 520),
      current: CGPoint(x: 530, y: 570), expected: CGRect(x: 100, y: 100, width: 430, height: 470))
    check(
      corner: .bottomLeft, start: CGPoint(x: 100, y: 100),
      current: CGPoint(x: 50, y: 50), expected: CGRect(x: 50, y: 50, width: 430, height: 470))
    check(
      corner: .topLeft, start: CGPoint(x: 100, y: 520),
      current: CGPoint(x: 50, y: 570), expected: CGRect(x: 50, y: 100, width: 430, height: 470))
    check(
      corner: .bottomRight, start: CGPoint(x: 480, y: 100),
      current: CGPoint(x: -520, y: 1100), expected: CGRect(x: 100, y: 200, width: 340, height: 320))
    check(
      corner: .topLeft, start: CGPoint(x: 100, y: 520),
      current: CGPoint(x: 1100, y: -480), expected: CGRect(x: 140, y: 100, width: 340, height: 320))
  }

  private static func check(
    corner: WindowCorner, start: CGPoint, current: CGPoint, expected: CGRect
  ) {
    let actual = WindowResize.frame(
      initial: initial, start: start, current: current, corner: corner, minSize: minimum)
    precondition(actual == expected, "\(corner.rawValue): \(actual) != \(expected)")
  }
}
