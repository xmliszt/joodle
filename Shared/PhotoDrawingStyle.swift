import Foundation

enum PhotoDrawingStyle {
  static let edgeWidth: CGFloat = 1.25
  static let outlineWidth = DOODLE_LINE_WIDTH + 2 * edgeWidth
  static let edgeOpacity = 0.55

  static func coverZoom(radians: Double) -> Double {
    abs(cos(radians)) + abs(sin(radians))
  }
}
