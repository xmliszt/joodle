import Accelerate
import SwiftUI

/// A finished picture as a sticker. Every finish keeps the whole square with its round corners.
struct StickerPicture {
  typealias Stroke = StickerRenderer.Stroke

  private static let bounds = CGRect(x: 0, y: 0, width: StickerRenderer.side, height: StickerRenderer.side)
  private static let square = bounds.insetBy(dx: 12, dy: 12)
  private static let radius: CGFloat = 60
  private static let border: CGFloat = 14
  private static let shine: CGFloat = 0.6

  private let photo: CGImage
  private let color: UIColor

  init?(_ data: Data, jpeg: Data, color: UIColor) {
    guard let drawing = PhotoDrawing(data),
      let photo = drawing.render(jpeg: jpeg, pixels: Int(Self.square.width), cornerRadius: 0, outlining: nil)
    else { return nil }
    self.photo = photo
    self.color = color
  }

  private static func area(for finish: StickerFinish) -> CGRect {
    switch finish {
    case .original: square
    case .outline, .puffy, .shiny: square.insetBy(dx: border, dy: border)
    // The dark edge below needs the room.
    case .comic: square.insetBy(dx: border, dy: border).offsetBy(dx: 0, dy: -2)
    }
  }

  private static func shape(_ rect: CGRect) -> CGPath {
    let radius = max(0, radius - (square.width - rect.width) / 2)
    return Path(roundedRect: rect, cornerRadius: radius, style: .continuous).cgPath
  }

  private static func fill(_ rect: CGRect, _ color: UIColor, in context: CGContext) {
    context.setFillColor(color.cgColor)
    context.addPath(shape(rect))
    context.fillPath()
  }

  /// Draw everything under the lines. All frames of a replay share it.
  func backdrop(for finish: StickerFinish) -> UIImage {
    let area = Self.area(for: finish)
    return StickerRenderer.imageRenderer.image { output in
      let context = output.cgContext
      switch finish {
      case .original: break
      case .outline: Self.fill(Self.square, .white, in: context)
      case .comic:
        let edge = area.insetBy(dx: -16, dy: -16)
        for drop in [0, 10.0] {
          Self.fill(edge.offsetBy(dx: 0, dy: drop + 1), UIColor(stickerRGB: 0x271629), in: context)
        }
        Self.fill(area.insetBy(dx: -10, dy: -10), UIColor(stickerRGB: 0xffdb40), in: context)
      case .puffy: Self.drawRim(in: context)
      case .shiny:
        Self.fill(Self.square, .white, in: context)
        context.saveGState()
        context.addPath(Self.shape(Self.square.insetBy(dx: 2, dy: 2)))
        context.clip()
        Self.drawFoil(in: context)
        Self.fill(Self.square, .white.withAlphaComponent(0.3), in: context)
        context.restoreGState()
      }

      context.saveGState()
      context.addPath(Self.shape(area))
      context.clip()
      UIImage(cgImage: finish == .comic ? Self.vivid(photo) ?? photo : photo).draw(in: area)
      if finish == .puffy { Self.drawWarmth(in: context) }
      context.restoreGState()
      if finish == .comic { Self.drawDots(in: context, over: area.insetBy(dx: -10, dy: -10)) }
    }
  }

  /// Draw some or all lines over a backdrop, then what lies above them.
  func image(for finish: StickerFinish, lines: [Stroke], on backdrop: UIImage, reflection: CGFloat? = 0) -> UIImage {
    let area = Self.area(for: finish)
    let strokes = CGMutablePath()
    for (path, dot) in lines {
      if dot {
        strokes.addDot(at: CGPoint(x: path.boundingBox.midX, y: path.boundingBox.midY))
      } else {
        strokes.addPath(path)
      }
    }
    return StickerRenderer.imageRenderer.image { output in
      let context = output.cgContext
      backdrop.draw(in: Self.bounds)
      context.addPath(Self.shape(area))
      context.clip()
      context.saveGState()
      context.translateBy(x: area.minX, y: area.minY)
      context.scaleBy(x: area.width / CANVAS_SIZE, y: area.height / CANVAS_SIZE)
      context.strokeOnPhoto(strokes, color: color.cgColor)
      context.restoreGState()
      if finish == .puffy { Self.drawGloss(in: context) }
      if finish == .shiny {
        context.setBlendMode(.screen)
        context.setAlpha(0.43)
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        Self.drawFoil(in: context)
        context.endTransparencyLayer()
        context.setBlendMode(.normal)
        context.setAlpha(1)
        if let reflection { Self.drawShine(reflection, in: context) }
      }
    }
  }

  // MARK: - Comic

  /// Raise the saturation and contrast of the photo.
  private static func vivid(_ photo: CGImage) -> CGImage? {
    guard let context = CGContext(data: nil, width: photo.width, height: photo.height, bitsPerComponent: 8,
      bytesPerRow: photo.width * 4, space: photo.colorSpace ?? CGColorSpaceCreateDeviceRGB(),
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return nil }
    context.draw(photo, in: CGRect(x: 0, y: 0, width: photo.width, height: photo.height))
    var pixels = vImage_Buffer(data: context.data, height: vImagePixelCount(photo.height),
      width: vImagePixelCount(photo.width), rowBytes: context.bytesPerRow)
    let saturation = 1.3, contrast = 1.35, luminance = [0.2126, 0.7152, 0.0722]
    var matrix = [Int16](repeating: 0, count: 16)
    for source in 0..<3 {
      for target in 0..<3 {
        let share = luminance[source] * (1 - saturation) + (source == target ? saturation : 0)
        matrix[source * 4 + target] = Int16((share * contrast * 256).rounded())
      }
    }
    matrix[15] = 256
    let shift = Int32((1 - contrast) / 2 * 255 * 256)
    let failed = vImageMatrixMultiply_ARGB8888(&pixels, &pixels, matrix, 256, nil, [shift, shift, shift, 0],
      vImage_Flags(kvImageNoFlags))
    return failed == kvImageNoError ? context.makeImage() : nil
  }

  private static func drawDots(in context: CGContext, over rect: CGRect) {
    context.saveGState()
    context.addPath(shape(rect))
    context.clip()
    context.setBlendMode(.multiply)
    context.setFillColor(UIColor(stickerRGB: 0xf05b23).cgColor)
    for y in stride(from: rect.minY + 4, to: rect.maxY, by: 10) {
      for x in stride(from: rect.minX + 4, to: rect.maxX, by: 10) {
        context.fillEllipse(in: CGRect(x: x, y: y, width: 2.3, height: 2.3))
      }
    }
    context.restoreGState()
  }

  // MARK: - Puffy

  private static func drawRim(in context: CGContext) {
    func paint(_ rect: CGRect, _ colors: [Int], _ stops: [CGFloat], end: CGPoint) {
      context.saveGState()
      context.addPath(shape(rect))
      context.clip()
      if let gradient = StickerRenderer.gradient(colors.map(UIColor.init(stickerRGB:)), stops) {
        context.drawLinearGradient(gradient, start: square.origin, end: end,
          options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
      }
      context.restoreGState()
    }
    paint(square, [0xf7ece7, 0xb76037, 0xa64818], [0, 0.12, 1], end: CGPoint(x: square.minX, y: square.maxY))
    paint(square.insetBy(dx: 4, dy: 4), [0xfff8eb, 0xfbdbb2, 0xfab775, 0xe97e32, 0xd06321], [0, 0.3, 0.62, 0.8, 0.9],
      end: CGPoint(x: square.minX + 147, y: square.minY + 460))
  }

  private static func drawWarmth(in context: CGContext) {
    let colors = [0, 0.26].map { UIColor(stickerRGB: 0xe36300).withAlphaComponent($0) }
    guard let gradient = StickerRenderer.gradient(colors, [0, 1]) else { return }
    let center = CGPoint(x: 100, y: -200)
    context.drawRadialGradient(gradient, startCenter: center, startRadius: 380, endCenter: center, endRadius: 633, options: [])
  }

  private static func drawGloss(in context: CGContext) {
    func fade(_ alpha: CGFloat, from start: CGPoint, to end: CGPoint) {
      guard let gradient = StickerRenderer.gradient([.white.withAlphaComponent(alpha), .white.withAlphaComponent(0)], [0, 1])
      else { return }
      context.drawLinearGradient(gradient, start: start, end: end, options: .drawsBeforeStartLocation)
    }
    fade(0.46, from: CGPoint(x: 26, y: 26), to: CGPoint(x: 72, y: 176))
    let gleam = CGMutablePath()
    gleam.move(to: CGPoint(x: 50, y: 106))
    gleam.addCurve(to: CGPoint(x: 214, y: 81), control1: CGPoint(x: 95, y: 106), control2: CGPoint(x: 150, y: 96))
    gleam.addCurve(to: CGPoint(x: 302, y: 50), control1: CGPoint(x: 255, y: 72), control2: CGPoint(x: 302, y: 66))
    gleam.addCurve(to: CGPoint(x: 280, y: 26), control1: CGPoint(x: 302, y: 36), control2: CGPoint(x: 295, y: 27))
    gleam.addLine(to: CGPoint(x: 190, y: 27))
    gleam.addCurve(to: CGPoint(x: 36, y: 80), control1: CGPoint(x: 120, y: 30), control2: CGPoint(x: 40, y: 55))
    gleam.addCurve(to: CGPoint(x: 50, y: 106), control1: CGPoint(x: 32, y: 98), control2: CGPoint(x: 38, y: 106))
    context.addPath(gleam)
    context.clip()
    fade(0.46, from: CGPoint(x: 80, y: 40), to: CGPoint(x: 140, y: 150))
  }

  // MARK: - Shiny

  private static func drawFoil(in context: CGContext) {
    let colors = [0xcdd0f2, 0x79f4f4, 0xdefab4, 0xfffcc8, 0xfefdf4, 0xf69cde, 0xcdbeee, 0xabe1fb, 0xebe49a, 0xffe673]
    let stops: [CGFloat] = [0, 0.14, 0.3, 0.36, 0.45, 0.6, 0.7, 0.8, 0.9, 1]
    guard let gradient = StickerRenderer.gradient(colors.map(UIColor.init(stickerRGB:)), stops) else { return }
    context.drawLinearGradient(gradient, start: square.origin, end: CGPoint(x: square.minX + 461, y: square.minY + 154),
      options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
  }

  private static func drawShine(_ reflection: CGFloat, in context: CGContext) {
    context.setAlpha(shine)
    context.beginTransparencyLayer(auxiliaryInfo: nil)
    StickerRenderer.drawReflection(reflection, in: context)
    context.endTransparencyLayer()
  }

  /// Where the moving shine shows, and how strongly.
  static let reflectionMask = StickerRenderer.imageRenderer.image {
    fill(area(for: .shiny), .white.withAlphaComponent(shine), in: $0.cgContext)
  }

  /// If `true`, this Original or Shiny sticker holds a photo.
  /// Its square reaches 12 px from both sides. Lines in these finishes end 19 px from them.
  static func holdsPhoto(_ frame: CGImage) -> Bool {
    let scale = CGFloat(frame.width) / bounds.width
    let left = (15.5 * scale).rounded(.down)
    return [left, CGFloat(frame.width) - 1 - left].allSatisfy { x in
      var alpha: UInt8 = 0
      return withUnsafeMutablePointer(to: &alpha) { pixel in
        guard let context = CGContext(data: pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 1,
          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue)
        else { return false }
        context.draw(frame, in: CGRect(x: -x, y: -CGFloat(frame.height / 2),
          width: CGFloat(frame.width), height: CGFloat(frame.height)))
        return pixel.pointee > 127
      }
    }
  }

  /// Take the still shine out of a saved Shiny picture, so that the book can move it.
  static func withoutReflection(_ frame: CGImage) -> CGImage? {
    let side = frame.width
    func canvas() -> CGContext? {
      CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    }
    guard let picture = canvas(), let shine = canvas(), let reflection = reflectionLayer.cgImage,
      let colors = picture.data?.assumingMemoryBound(to: UInt8.self),
      let white = shine.data?.assumingMemoryBound(to: UInt8.self)
    else { return nil }
    let bounds = CGRect(x: 0, y: 0, width: side, height: side)
    picture.draw(frame, in: bounds)
    shine.interpolationQuality = .high
    shine.draw(reflection, in: bounds)
    for pixel in stride(from: 0, to: side * side * 4, by: 4) where white[pixel + 3] > 0 {
      let added = Int(white[pixel + 3])
      for channel in pixel..<(pixel + 3) {
        colors[channel] = UInt8(max(0, min(255, (Int(colors[channel]) - added) * 255 / (255 - added))))
      }
    }
    return picture.makeImage()
  }

  private static let reflectionLayer = StickerRenderer.imageRenderer.image { output in
    let context = output.cgContext
    context.addPath(shape(area(for: .shiny)))
    context.clip()
    drawShine(0, in: context)
  }
}
