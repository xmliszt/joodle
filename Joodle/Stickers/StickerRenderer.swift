import SwiftUI

struct StickerRenderer {
  static let side = 408
  private let bounds = CGRect(x: 0, y: 0, width: side, height: side)
  private let inkColor: UIColor
  private let ink: CGImage
  private let keyline: CGImage?
  private let cutout: CGImage
  private let border: CGImage
  private let rim: CGImage

  init(drawingData: Data, inkColor: UIColor) throws {
    try self.init(Drawing(drawingData: drawingData, inkColor: inkColor))
  }

  init(_ drawing: Drawing) throws {
    try self.init(paths: drawing.paths, inkColor: drawing.ink)
  }

  struct Drawing {
    let paths: [Stroke]
    let ink: UIColor
    let supportsAnimation: Bool
    private(set) var picture: StickerPicture?

    init(_ source: StickerSource, photo: Data? = nil, animationOnly: Bool = false) throws {
      try self.init(drawingData: source.drawingData, inkColor: source.ink, animationOnly: animationOnly)
      picture = photo.flatMap { StickerPicture(source.drawingData, jpeg: $0, color: source.photoInk) }
    }

    fileprivate init(drawingData: Data, inkColor: UIColor, animationOnly: Bool = false) throws {
      try Task.checkCancellation()
      let withinSizeLimit = drawingData.count <= 2_000_000
      if animationOnly && !withinSizeLimit { throw StickerAnimation.Failure.tooComplex }
      let strokes = try JSONDecoder().decode([PathData].self, from: drawingData)
      supportsAnimation = withinSizeLimit && strokes.count <= StickerAnimation.maximumStrokes
        && strokes.reduce(0, { $0 + $1.points.count }) <= 24_000
      if animationOnly && !supportsAnimation { throw StickerAnimation.Failure.tooComplex }
      paths = StickerRenderer.paths(for: strokes)
      ink = inkColor
    }
  }

  typealias Stroke = (path: CGPath, dot: Bool)

  private static func paths(for strokes: [PathData]) -> [Stroke] {
    strokes.filter { !$0.points.isEmpty }.map { stroke in
      (path: stroke.makePath().cgPath, dot: stroke.isDot || stroke.points.count == 1)
    }
  }

  static func frame(paths: [Stroke], inkColor: UIColor, drawingBounds: CGRect, finish: StickerFinish) throws -> UIImage {
    let renderer = try StickerRenderer(paths: paths, inkColor: inkColor, drawingBounds: drawingBounds, finish: finish)
    return renderer.image(for: finish)
  }

  private init(paths: [Stroke], inkColor: UIColor, drawingBounds: CGRect? = nil, finish: StickerFinish? = nil) throws {
    self.inkColor = inkColor
    let box = drawingBounds ?? paths.reduce(CGRect.null) { $0.union($1.path.boundingBoxOfPath) }
    guard !box.isNull, !box.isInfinite else { throw CocoaError(.fileReadCorruptFile) }
    let scale = 352 / max(60, box.width + DRAWING_LINE_WIDTH, box.height + DRAWING_LINE_WIDTH)
    let side = Self.side
    func mask(expand: CGFloat, filled: Bool) throws -> CGImage {
      try Task.checkCancellation()
      guard let canvas = CGContext(
        data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side,
        space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue
      ), let pixels = canvas.data?.assumingMemoryBound(to: UInt8.self)
      else { throw CocoaError(.fileReadUnknown) }

      canvas.translateBy(x: CGFloat(side) / 2, y: CGFloat(side) / 2)
      canvas.scaleBy(x: scale, y: scale)
      canvas.translateBy(x: -box.midX, y: -box.midY)
      canvas.setLineCap(.round)
      canvas.setLineJoin(.round)
      canvas.setStrokeColor(gray: 1, alpha: 1)
      canvas.setFillColor(gray: 1, alpha: 1)
      for (path, dot) in paths {
        try Task.checkCancellation()
        if dot {
          canvas.fillEllipse(in: path.boundingBoxOfPath.insetBy(dx: -expand / scale, dy: -expand / scale))
        } else {
          canvas.setLineWidth(DRAWING_LINE_WIDTH + 2 * expand / scale)
          canvas.addPath(path)
          canvas.strokePath()
        }
      }
      guard UnsafeBufferPointer(start: pixels, count: side * side).contains(where: { $0 > 0 })
      else { throw CocoaError(.fileReadCorruptFile) }
      if filled { Self.fillEnclosedAreas(pixels) }
      guard let image = canvas.makeImage() else { throw CocoaError(.fileReadUnknown) }
      return image
    }

    ink = try mask(expand: 0, filled: false)
    var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0
    inkColor.getRed(&red, green: &green, blue: &blue, alpha: nil)
    let lightness = 0.2126 * red + 0.7152 * green + 0.0722 * blue
    let needsBorder = finish == nil || finish == .outline
    let needsCutout = finish != .original && finish != .outline
    keyline = needsBorder && lightness > 0.7 ? try mask(expand: 2, filled: false) : nil
    cutout = needsCutout ? try mask(expand: 5, filled: true) : ink
    rim = needsCutout ? try mask(expand: 9, filled: true) : ink
    border = needsBorder ? try mask(expand: 15, filled: true) : ink
  }

  private static func fillEnclosedAreas(_ pixels: UnsafeMutablePointer<UInt8>) {
    let count = side * side
    var exterior = [Bool](repeating: false, count: count)
    var stack = [0]
    func visit(_ index: Int) {
      if !exterior[index], pixels[index] < 128 {
        exterior[index] = true
        stack.append(index)
      }
    }
    while let index = stack.popLast() {
      if index >= side { visit(index - side) }
      if index < count - side { visit(index + side) }
      if index % side > 0 { visit(index - 1) }
      if index % side < side - 1 { visit(index + 1) }
    }
    for index in 0..<count where !exterior[index] {
      pixels[index] = 255
    }
  }

  static var imageRenderer: UIGraphicsImageRenderer { imageRenderer(side: side) }

  private static func imageRenderer(side: Int) -> UIGraphicsImageRenderer {
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    format.preferredRange = .standard
    return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format)
  }

  /// Draw a sticker at the size for a file that is too large at full size.
  static func reduced(_ image: UIImage) -> UIImage {
    imageRenderer(side: 300).image { context in
      context.cgContext.interpolationQuality = .high
      image.draw(in: context.format.bounds)
    }
  }

  static let foil = imageRenderer.image { drawFoil(in: $0.cgContext, reflection: nil) }
  static let reflectedFoil = imageRenderer.image { drawFoil(in: $0.cgContext, reflection: 0) }
  static let reflectionColors = [0, 0.92, 0.08, 0.76, 0].map { UIColor.white.withAlphaComponent($0) }
  static let reflectionStops: [CGFloat] = [0.31, 0.45, 0.54, 0.59, 0.62]

  static func gradient(_ colors: [UIColor], _ stops: [CGFloat]) -> CGGradient? {
    CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors.map(\.cgColor) as CFArray, locations: stops)
  }

  private static func drawFoil(in context: CGContext, reflection: CGFloat?) {
    let foil = [0xdb97fb, 0xa9d9fa, 0x9af4dc, 0xfff4ae, 0xffb491, 0xdb9cfc].map(UIColor.init(stickerRGB:))
    if let color = gradient(foil, [0, 0.22, 0.39, 0.55, 0.72, 1]) {
      context.drawLinearGradient(color, start: .zero, end: CGPoint(x: 347, y: 408), options: .drawsAfterEndLocation)
    }
    if let reflection { drawReflection(reflection, in: context) }
  }

  static func drawReflection(_ reflection: CGFloat, in context: CGContext) {
    guard let shine = gradient(reflectionColors, reflectionStops) else { return }
    let shift = reflection * CGFloat(side)
    context.drawLinearGradient(shine, start: CGPoint(x: shift, y: 102),
      end: CGPoint(x: shift + CGFloat(side), y: 265), options: [])
  }

  func reflectionMask() -> UIImage {
    Self.imageRenderer.image { output in
      let context = output.cgContext
      context.clip(to: bounds, mask: cutout)
      context.fill(bounds)
      context.clip(to: bounds, mask: ink)
      context.clear(bounds)
    }
  }

  func image(for finish: StickerFinish, reflection: CGFloat? = 0) -> UIImage {
    Self.imageRenderer.image { output in
      let context = output.cgContext
      func paint(_ mask: CGImage, _ color: UIColor, offset: CGSize = .zero) {
        context.saveGState()
        context.translateBy(x: offset.width, y: offset.height)
        context.clip(to: bounds, mask: mask)
        context.setFillColor(color.cgColor)
        context.fill(bounds)
        context.restoreGState()
      }
      switch finish {
      case .original:
        paint(ink, inkColor)
      case .outline:
        paint(border, .white)
        if let keyline { paint(keyline, .black.withAlphaComponent(0.55)) }
        paint(ink, inkColor)
      case .comic:
        let black = UIColor(stickerRGB: 0x271629)
        paint(rim, black, offset: CGSize(width: 10, height: 13))
        paint(rim, black)
        context.saveGState()
        context.clip(to: bounds, mask: cutout)
        UIColor(stickerRGB: 0xffe253).setFill()
        context.fill(bounds)
        UIColor(stickerRGB: 0xf05b23).setFill()
        for y in stride(from: 0, to: Self.side, by: 13) {
          for x in stride(from: 0, to: Self.side, by: 13) {
            context.fillEllipse(in: CGRect(x: x, y: y, width: 5, height: 5))
          }
        }
        context.restoreGState()
        paint(ink, black)
      case .puffy:
        paint(rim, UIColor(stickerRGB: 0xea7636))
        context.saveGState()
        context.clip(to: bounds, mask: cutout)
        let colors = [0xfff6da, 0xffc184, 0xff8a45, 0xcc5520].map(UIColor.init(stickerRGB:))
        if let gel = Self.gradient(colors, [0, 0.6, 0.85, 1]) {
          let center = CGPoint(x: 174, y: 150)
          context.drawRadialGradient(gel, startCenter: center, startRadius: 0, endCenter: center,
            endRadius: 252, options: .drawsAfterEndLocation)
        }
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        paint(cutout, .white.withAlphaComponent(0.85), offset: CGSize(width: 9, height: 10))
        context.setBlendMode(.destinationOut)
        paint(cutout, .white, offset: CGSize(width: 16, height: 21))
        context.endTransparencyLayer()
        context.restoreGState()
        paint(ink, UIColor(stickerRGB: 0x9b381a))
      case .shiny:
        paint(rim, .white)
        context.saveGState()
        context.clip(to: bounds, mask: cutout)
        Self.drawFoil(in: context, reflection: reflection)
        context.restoreGState()
        paint(ink, UIColor(stickerRGB: 0x7a3353))
      }
    }
  }
}

extension UIColor {
  convenience init(stickerRGB value: Int) {
    self.init(red: CGFloat(value >> 16) / 255, green: CGFloat(value >> 8 & 255) / 255,
      blue: CGFloat(value & 255) / 255, alpha: 1)
  }
}
