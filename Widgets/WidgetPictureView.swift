import SwiftUI
import WidgetKit

/// The only picture of a widget. Without a kept photo it shows `lines`.
struct SinglePictureView<Lines: View>: View {
  let drawingData: Data
  /// The color of the lines on a photo.
  let color: Color
  @ViewBuilder let lines: Lines

  @Environment(\.widgetFamily) private var family
  @Environment(\.displayScale) private var displayScale

  var body: some View {
    // The photo would be hard to make out in the round Lock Screen widgets.
    if family == .accessoryCircular {
      lines
    } else {
      GeometryReader { geometry in
        let side = min(geometry.size.width, geometry.size.height)
        Group {
          if let image = WidgetDataManager.shared.loadPicture(
            .single, for: drawingData, pixels: Int(side * displayScale)
          ) {
            Image(decorative: image, scale: 1).photoStyle()
              .frame(width: side, height: side)
              .overlay { ToneLinesOnPhoto(drawing: drawingData, color: color, side: side) }
              .clipShape(RoundedRectangle(cornerRadius: min(side * 0.15, 20), style: .continuous))
          } else {
            lines
          }
        }
        .frame(width: geometry.size.width, height: geometry.size.height)
      }
    }
  }
}

/// A doodle in a cell of the Week and Month widgets.
struct GridDoodleView: View {
  let drawingData: Data
  let color: Color
  let side: CGFloat
  /// If `true`, the cell shows a mood. The doodle then keeps `color`, and a photo gets a border in it.
  var showsMood = false

  var body: some View {
    if let image = WidgetDataManager.shared.loadPicture(.cell, for: drawingData, pixels: WidgetPicture.cell.rawValue) {
      let border = PhotoBorder.widget
      Image(decorative: image, scale: 1).photoStyle()
        .clipShape(RoundedRectangle(cornerRadius: showsMood ? border.photoRadius : 0))
        .inSystemTone()
        .padding(showsMood ? border.inset : 0)
        .overlay {
          if showsMood {
            FullColorLayer(size: CGSize(width: side, height: side)) {
              LinesOnPhoto(drawing: drawingData, color: color, side: side - 2 * border.inset)
                .clipShape(RoundedRectangle(cornerRadius: border.photoRadius))
                .padding(border.inset)
                .overlay { RoundedRectangle(cornerRadius: border.radius).strokeBorder(color, lineWidth: border.width) }
            }
          } else {
            ToneLinesOnPhoto(drawing: drawingData, color: color, side: side)
          }
        }
    } else if showsMood {
      FullColorLayer(size: CGSize(width: side, height: side)) { lines }
    } else {
      lines.widgetAccentable()
    }
  }

  private var lines: some View {
    WidgetGridDoodleCanvas(drawingData: drawingData, themeColor: color)
  }
}

/// The lines of a doodle with their white outline, to lie on its photo.
private struct LinesOnPhoto: View {
  let drawing: Data
  /// The color of the lines, or `nil` for the outline alone.
  let color: Color?
  let side: CGFloat

  var body: some View {
    Canvas { context, _ in
      guard let strokes = PhotoDrawing(drawing)?.strokes else { return }
      let lineWidth = PhotoDrawingStyle.lineWidth(side: side)
      func stroke(_ color: Color, width: CGFloat) {
        context.stroke(Path(strokes), with: .color(color),
                       style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
      }
      context.scaleBy(x: side / DOODLE_CANVAS_SIZE, y: side / DOODLE_CANVAS_SIZE)
      stroke(.white.opacity(PhotoDrawingStyle.outlineOpacity), width: PhotoDrawingStyle.outlineWidth(lineWidth: lineWidth))
      if let color { stroke(color.onPhoto, width: lineWidth) }
    }
    .frame(width: side, height: side)
  }
}

/// `LinesOnPhoto` in the theme color, or in black where the system takes the theme color away.
private struct ToneLinesOnPhoto: View {
  let drawing: Data
  let color: Color
  let side: CGFloat

  @Environment(\.widgetRenderingMode) private var renderingMode
  @Environment(\.displayScale) private var displayScale

  var body: some View {
    if #available(iOS 18, *), renderingMode == .accented {
      // The system fills everything but pictures with white. A mask is a picture in black,
      // and a quarter of the size of one in color.
      LinesOnPhoto(drawing: drawing, color: nil, side: side)
        .overlay {
          if let mask = PhotoDrawing(drawing)?.lines(
            pixels: Int(side * displayScale), cornerRadius: 0, lineWidth: PhotoDrawingStyle.lineWidth(side: side)
          ) {
            Image(decorative: mask, scale: 1).resizable().widgetAccentedRenderingMode(.fullColor)
          }
        }
    } else {
      LinesOnPhoto(drawing: drawing, color: color, side: side)
    }
  }
}

private extension Image {
  /// Take the tone of the system in the tinted and clear styles, which would fill the picture with one color.
  @ViewBuilder
  func photoStyle() -> some View {
    let image = resizable().interpolation(.high)
    if #available(iOS 18, *) {
      // The system makes the dark parts transparent. This shade keeps them dark and lets the tint through.
      image.widgetAccentedRenderingMode(.accentedDesaturated)
        .background { Image.shade.resizable().widgetAccentedRenderingMode(.fullColor) }
    } else {
      image
    }
  }

  static let shade = Image(uiImage: UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1)).image {
    UIColor(white: 0, alpha: 0.6).setFill()
    $0.fill($0.format.bounds)
  })
}
