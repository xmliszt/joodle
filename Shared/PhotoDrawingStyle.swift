import SwiftUI

struct PhotoBorder {
  let radius: CGFloat
  let width: CGFloat

  var inset: CGFloat { width + 1 }
  var photoRadius: CGFloat { radius - inset }

  static func calendar(side: CGFloat) -> Self { Self(radius: side / 5, width: 2) }
  static let widget = Self(radius: 4, width: 2)
  static let card = Self(radius: 20, width: 3)

  static func widgetPhoto(showsMood: Bool) -> RoundedRectangle {
    RoundedRectangle(cornerRadius: showsMood ? widget.photoRadius : 0)
  }
}

enum PhotoDrawingStyle {
  static let outlineOpacity = 0.9

  /// Return the width of a line in canvas units for a picture `side` points wide, at least 1 pt on the screen.
  static func lineWidth(side: CGFloat) -> CGFloat {
    max(DOODLE_LINE_WIDTH, DOODLE_CANVAS_SIZE / side)
  }

  /// Return the width of the white outline from edge to edge, in proportion to its line.
  static func outlineWidth(lineWidth: CGFloat) -> CGFloat { lineWidth * 1.8 }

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
