import SwiftUI

enum PhotoDrawingStyle {
  /// How far the white outline reaches past a line on each side, in canvas units.
  static let outlineReach: CGFloat = 2
  static let outlineOpacity = 0.9
  static let edgeOpacity = 0.55
  static let outlineWidth = DOODLE_LINE_WIDTH + 2.5

  /// Return the width of a line in canvas units for a picture `side` points wide, at least 1 pt on the screen.
  static func lineWidth(side: CGFloat) -> CGFloat {
    max(DOODLE_LINE_WIDTH, DOODLE_CANVAS_SIZE / side)
  }

  static func outlineWidth(lineWidth: CGFloat) -> CGFloat { lineWidth + 2 * outlineReach }

  static func coverZoom(radians: Double) -> Double {
    abs(cos(radians)) + abs(sin(radians))
  }
}

extension UIColor {
  /// The shade for light mode, which a line on a photo has in dark mode too.
  var onPhoto: UIColor { resolvedColor(with: UITraitCollection(userInterfaceStyle: .light)) }
}

extension Color {
  /// The shade for light mode, which a line on a photo has in dark mode too.
  var onPhoto: Color { Color(uiColor: UIColor(self).onPhoto) }
}
