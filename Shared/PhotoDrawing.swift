import Foundation
import ImageIO

/// A drawing on its kept photo.
struct PhotoDrawing: Equatable {
  let drawing: Data
  private let link: PhotoLink
  var photoID: UUID { link.photoID }

  init?(_ drawing: Data) {
    guard let link = PhotoLink.read(drawing), link.role == .kept else { return nil }
    self.drawing = drawing
    self.link = link
  }

  /// Render the photo with the outline of its lines, but not the lines.
  /// - Parameters:
  ///   - cornerRadius: The radius of the corners in output pixels.
  ///   - outlining: The width of the lines to outline in canvas units, or `nil` for the photo alone.
  func render(jpeg: Data, pixels: Int, cornerRadius: CGFloat, outlining lineWidth: CGFloat?) -> CGImage? {
    let zoom = max(link.zoom, PhotoDrawingStyle.coverZoom(radians: link.radians))
    let options = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceThumbnailMaxPixelSize: Int(min(2048, ceil(Double(pixels) * zoom)))
    ] as CFDictionary
    guard let source = CGImageSourceCreateWithData(jpeg as CFData, nil),
          let photo = CGImageSourceCreateThumbnailAtIndex(source, 0, options),
          let space = CGColorSpace(name: CGColorSpace.sRGB),
          let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
            bytesPerRow: 0, space: space,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return nil }

    let side = DOODLE_CANVAS_SIZE
    context.useCanvasCoordinates(pixels: pixels, cornerRadius: cornerRadius)
    context.saveGState()
    context.translateBy(x: side / 2 + link.dx, y: side / 2 + link.dy)
    context.rotate(by: link.radians)
    context.scaleBy(x: zoom, y: -zoom)
    context.translateBy(x: -side / 2, y: -side / 2)
    context.draw(photo, in: CGRect(x: 0, y: 0, width: side, height: side))
    context.restoreGState()

    if let lineWidth {
      guard let strokes else { return nil }
      context.strokeOutline(of: strokes, lineWidth: lineWidth)
    }
    return context.makeImage()
  }

  /// Render the lines as a mask that takes any color, to lie on a picture with the same corners.
  func lines(pixels: Int, cornerRadius: CGFloat, lineWidth: CGFloat) -> CGImage? {
    guard let strokes,
          let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
            bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue)
    else { return nil }
    context.useCanvasCoordinates(pixels: pixels, cornerRadius: cornerRadius)
    context.strokeLines(strokes, width: lineWidth)
    return context.makeImage()
  }

  /// All lines as one path, so that the translucent outline stays even where they cross.
  var strokes: CGPath? {
    guard let lines = try? JSONDecoder().decode([DoodlePathData].self, from: drawing) else { return nil }
    let strokes = CGMutablePath()
    for line in lines {
      guard let first = line.points.first else { continue }
      if line.isDot || line.points.count == 1 {
        strokes.addDot(at: first)
      } else {
        strokes.addLines(between: line.points)
      }
    }
    return strokes
  }
}

extension PhotoDrawing {
  private var ink: PhotoLink.Ink { link.ink ?? .black }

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

extension CGContext {
  /// Draw lines and their white outline in canvas coordinates.
  func strokeOnPhoto(_ strokes: CGPath, color: CGColor) {
    strokeOutline(of: strokes)
    setStrokeColor(color)
    strokeLines(strokes, width: DOODLE_LINE_WIDTH)
  }

  func strokeOutline(of strokes: CGPath, lineWidth: CGFloat = DOODLE_LINE_WIDTH) {
    setStrokeColor(CGColor(gray: 1, alpha: PhotoDrawingStyle.outlineOpacity))
    strokeLines(strokes, width: PhotoDrawingStyle.outlineWidth(lineWidth: lineWidth))
  }

  fileprivate func strokeLines(_ strokes: CGPath, width: CGFloat) {
    setLineCap(.round)
    setLineJoin(.round)
    setLineWidth(width)
    addPath(strokes)
    strokePath()
  }

  /// Draw from here on in canvas coordinates, inside the round corners.
  fileprivate func useCanvasCoordinates(pixels: Int, cornerRadius: CGFloat) {
    let scale = CGFloat(pixels) / DOODLE_CANVAS_SIZE
    let bounds = CGRect(x: 0, y: 0, width: DOODLE_CANVAS_SIZE, height: DOODLE_CANVAS_SIZE)
    let radius = cornerRadius / scale
    translateBy(x: 0, y: CGFloat(pixels))
    scaleBy(x: scale, y: -scale)
    addPath(CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil))
    clip()
  }
}

extension CGMutablePath {
  /// Add a line without length, which round caps draw as a dot.
  func addDot(at point: CGPoint) {
    move(to: point)
    addLine(to: point)
  }
}
