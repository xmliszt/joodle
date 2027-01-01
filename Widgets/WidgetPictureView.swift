import SwiftUI
import WidgetKit

// WidgetKit offers 58 pt inside a 72 pt Lock Screen slot, even with content margins disabled.
let lockScreenPictureInset: CGFloat = 7

/// The only picture of a widget. Without a kept photo it shows `lines`.
struct SinglePictureView<Lines: View>: View {
  let drawingData: Data
  /// The color of the lines on a photo.
  let color: Color
  @ViewBuilder let lines: Lines

  @Environment(\.widgetFamily) private var family
  @Environment(\.displayScale) private var displayScale
  @Environment(\.isLuminanceReduced) private var isLuminanceReduced
  @Environment(\.redactionReasons) private var redactionReasons

  var body: some View {
    GeometryReader { geometry in
      let inset = family == .accessoryCircular ? lockScreenPictureInset : 0
      let side = min(geometry.size.width, geometry.size.height) + 2 * inset
      let pixels = Int(side * displayScale)
      Group {
        if let image = WidgetDataManager.shared.loadPicture(.single, for: drawingData, pixels: pixels) {
          if family == .accessoryCircular || family == .accessoryRectangular {
            let radius = family == .accessoryCircular ? side / 2 : side * 0.15
            lockScreenPicture(image, side: side, pixels: pixels)
              .clipShape(RoundedRectangle(cornerRadius: radius, style: .circular))
          } else {
            Image(decorative: image, scale: 1).photoStyle()
              .frame(width: side, height: side)
              .overlay { ToneLinesOnPhoto(drawing: drawingData, color: color, side: side) }
              .clipShape(RoundedRectangle(cornerRadius: min(side * 0.15, 20), style: .continuous))
          }
        } else {
          lines.padding(family == .accessoryCircular ? 8 : 0)
        }
      }
      .frame(width: geometry.size.width, height: geometry.size.height)
    }
  }

  private func lockScreenPicture(_ image: CGImage, side: CGFloat, pixels: Int) -> some View {
    ZStack {
      if !isLuminanceReduced && !redactionReasons.contains(.privacy) {
        Image(decorative: image, scale: 1)
          .resizable()
          .opacity(0.55)
          .privacySensitive()
      }
      if let mask = PhotoDrawing(drawingData)?.lines(
        pixels: pixels, cornerRadius: 0, lineWidth: PhotoDrawingStyle.lineWidth(side: side)
      ) {
        Image(decorative: mask, scale: 1)
          .renderingMode(.template)
          .resizable()
          .foregroundStyle(.white)
      }
    }
    .frame(width: side, height: side)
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
      let corners = PhotoBorder.widgetPhoto(showsMood: showsMood)
      Image(decorative: image, scale: 1).photoStyle()
        .clipShape(corners)
        .inSystemTone()
        .padding(showsMood ? border.inset : 0)
        .overlay {
          if showsMood {
            FullColorLayer(size: CGSize(width: side, height: side)) {
              LinesOnPhoto(drawing: drawingData, color: color, side: side - 2 * border.inset)
                .clipShape(corners)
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
