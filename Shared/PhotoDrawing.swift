import Foundation
import ImageIO

/// A finished picture. Only a kept link can supply the ink.
struct PhotoDrawing: Equatable {
  let drawing: Data
  private let link: PhotoLink
  private let ink: PhotoLink.Ink
  var photoID: UUID { link.photoID }

  init?(_ drawing: Data) {
    guard let link = PhotoLink.read(drawing), let ink = link.ink else { return nil }
    self.drawing = drawing
    self.link = link
    self.ink = ink
  }

  /// Render in canvas coordinates, with the corner radius expressed in output pixels.
  func render(jpeg: Data, pixels: Int, cornerRadius: CGFloat, showsLines: Bool = true) -> CGImage? {
    let zoom = max(link.zoom, PhotoDrawingStyle.coverZoom(radians: link.radians))
    let options = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceThumbnailMaxPixelSize: Int(min(2048, ceil(Double(pixels) * zoom)))
    ] as CFDictionary
    guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
          let photo = CGImageSourceCreateThumbnailAtIndex(source, 0, options),
          let lines = try? JSONDecoder().decode([DoodlePathData].self, from: drawing),
          let space = CGColorSpace(name: CGColorSpace.sRGB),
          let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
            bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return nil }

    let side = DOODLE_CANVAS_SIZE
    let bounds = CGRect(x: 0, y: 0, width: side, height: side)
    let scale = CGFloat(pixels) / side
    let radius = cornerRadius / scale
    context.translateBy(x: 0, y: CGFloat(pixels))
    context.scaleBy(x: scale, y: -scale)
    context.addPath(CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil))
    context.clip()

    context.saveGState()
    context.translateBy(x: side / 2 + link.dx, y: side / 2 + link.dy)
    context.rotate(by: link.radians)
    context.scaleBy(x: zoom, y: -zoom)
    context.translateBy(x: -side / 2, y: -side / 2)
    context.draw(photo, in: bounds)
    context.restoreGState()

    if showsLines {
      let strokes = CGMutablePath()
      for line in lines {
        guard let first = line.points.first else { continue }
        if line.isDot || line.points.count == 1 {
          strokes.addDot(at: first)
        } else {
          strokes.addLines(between: line.points)
        }
      }
      stroke(strokes, in: context)
    }
    return context.makeImage()
  }

  /// Draw the ink and its thin edge in canvas coordinates.
  /// All strokes share one path, so the translucent edge stays even where they cross.
  func stroke(_ strokes: CGPath, in context: CGContext) {
    context.setLineCap(.round)
    context.setLineJoin(.round)
    let color: CGFloat = ink == .black ? 0 : 1
    context.setStrokeColor(gray: 1 - color, alpha: PhotoDrawingStyle.edgeOpacity)
    context.setLineWidth(PhotoDrawingStyle.outlineWidth)
    context.addPath(strokes)
    context.strokePath()
    context.setStrokeColor(gray: color, alpha: 1)
    context.setLineWidth(DOODLE_LINE_WIDTH)
    context.addPath(strokes)
    context.strokePath()
  }
}

extension CGMutablePath {
  /// Add a line without length, which round caps draw as a dot.
  func addDot(at point: CGPoint) {
    move(to: point)
    addLine(to: point)
  }
}
