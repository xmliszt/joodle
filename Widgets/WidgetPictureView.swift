import SwiftUI
import WidgetKit

/// The only picture of a widget. Without a kept photo it shows `lines`.
struct SinglePictureView<Lines: View>: View {
  let drawingData: Data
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
  /// If `true`, a photo gets a border in `color`.
  var showsMood = false

  var body: some View {
    if let image = WidgetDataManager.shared.loadPicture(.cell, for: drawingData, pixels: WidgetPicture.cell.rawValue) {
      Image(decorative: image, scale: 1).photoStyle()
        .clipShape(RoundedRectangle(cornerRadius: showsMood ? 1.5 : 0))
        .padding(showsMood ? 3 : 0)
        .overlay {
          if showsMood {
            RoundedRectangle(cornerRadius: 4).strokeBorder(color, lineWidth: 2)
          }
        }
    } else {
      WidgetGridDoodleCanvas(drawingData: drawingData, themeColor: color)
    }
  }
}

private extension Image {
  /// Take the tone of the system in the tinted and clear styles, which would fill the picture with one color.
  @ViewBuilder
  func photoStyle() -> some View {
    let image = resizable().interpolation(.high)
    if #available(iOS 18, *) {
      image.widgetAccentedRenderingMode(.accentedDesaturated)
    } else {
      image
    }
  }
}
