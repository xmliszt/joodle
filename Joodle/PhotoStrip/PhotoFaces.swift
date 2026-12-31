import SwiftUI
import UIKit

typealias PhotoInk = PhotoLink.Ink

extension PhotoLink.Ink {
  var color: UIColor { self == .black ? .black : .white }
  var edge: UIColor { self == .black ? .white : .black }
}

struct PhotoPosition: Equatable {
  var zoom: CGFloat
  var rotation: Angle
  var offset: CGSize

  var transform: CGAffineTransform {
    PhotoBackdropGeometry.backdropTransform(zoom: zoom, rotation: rotation, offset: offset)
  }
}

struct PhotoFaces {
  let paper: CGImage
  let tracing: CGImage
  let kept: CGImage
  let miniature: Miniature
  let ink: PhotoInk

  struct Miniature {
    let sketch: CGImage
    let kept: CGImage
  }

  struct Input: Equatable {
    let image: UIImage
    let position: PhotoPosition
    let lines: [Path]
    let dots: [Bool]
    let paper: UIColor
    let accent: UIColor
    let scale: CGFloat
    var size = PhotoStripSize.regular
    var wiggle: Int?
  }
}

extension PhotoFaces.Input {
  private var square: CGRect { CGRect(x: 0, y: 0, width: CANVAS_SIZE, height: CANVAS_SIZE) }

  private func photo(in context: CGContext, opacity: CGFloat = 1) {
    context.saveGState()
    context.concatenate(position.transform)
    image.draw(in: square, blendMode: .normal, alpha: opacity)
    context.restoreGState()
  }

  func render(ink fixedInk: PhotoInk? = nil) -> PhotoFaces? {
    guard !Task.isCancelled else { return nil }
    let strokes = CGMutablePath()
    let points = lines.enumerated().map { index, path in
      let dot = index < dots.count && dots[index]
      let vertices = path.strokePoints(isDot: dot)
      let line = wiggle.map { WigglyStroke.path(points: vertices, isDot: dot, frame: $0) } ?? path
      if dot {
        let center = CGPoint(x: line.boundingRect.midX, y: line.boundingRect.midY)
        strokes.move(to: center)
        strokes.addLine(to: center)
      } else {
        strokes.addPath(line.cgPath)
      }
      return vertices
    }
    let ink = fixedInk ?? chooseInk(under: points)
    guard !Task.isCancelled else { return nil }
    let format = UIGraphicsImageRendererFormat()
    format.scale = scale
    format.preferredRange = .standard
    let mask = UIGraphicsImageRenderer(bounds: square, format: format).image { _ in
      UIColor.white.setStroke()
      let path = UIBezierPath(cgPath: strokes)
      path.lineWidth = DRAWING_LINE_WIDTH
      path.lineJoinStyle = .round
      path.lineCapStyle = .round
      path.stroke()
    }
    let side = size.sketchSide
    let sketch = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { renderer in
      renderer.cgContext.scaleBy(x: side / CANVAS_SIZE, y: side / CANVAS_SIZE)
      renderer.cgContext.setStrokeColor(accent.cgColor)
      renderer.cgContext.setLineWidth(size.tight ? 7.5 : 6.5)
      renderer.cgContext.setLineCap(.round)
      renderer.cgContext.setLineJoin(.round)
      renderer.cgContext.addPath(strokes)
      renderer.cgContext.strokePath()
    }
    format.opaque = true
    let renderer = UIGraphicsImageRenderer(bounds: square, format: format)
    func face(background: UIColor, alpha: CGFloat, color: UIColor, edge: UIColor? = nil) -> CGImage? {
      guard !Task.isCancelled else { return nil }
      return renderer.image { renderer in
        let context = renderer.cgContext
        background.setFill()
        context.fill(square)
        if alpha > 0 { photo(in: context, opacity: alpha) }
        if let edge {
          context.setStrokeColor(edge.withAlphaComponent(PhotoDrawingStyle.edgeOpacity).cgColor)
          context.setLineWidth(PhotoDrawingStyle.outlineWidth)
          context.setLineCap(.round)
          context.setLineJoin(.round)
          context.addPath(strokes)
          context.strokePath()
        }
        mask.withTintColor(color, renderingMode: .alwaysOriginal).draw(in: square)
      }.cgImage
    }
    guard let plain = face(background: paper, alpha: 0, color: accent),
          let guide = face(background: .white, alpha: 0.3, color: accent),
          let full = face(background: .white, alpha: 1, color: ink.color, edge: ink.edge),
          let sketchImage = sketch.cgImage
    else { return nil }
    let printSize = CGSize(width: size.printSide, height: size.printSide)
    let preview = UIGraphicsImageRenderer(size: printSize, format: format).image { _ in
      UIImage(cgImage: full).draw(in: CGRect(origin: .zero, size: printSize))
    }
    guard let thumbnail = preview.cgImage else { return nil }
    return PhotoFaces(paper: plain, tracing: guide, kept: full,
                      miniature: .init(sketch: sketchImage, kept: thumbnail), ink: ink)
  }

  func automaticInk() -> PhotoInk {
    chooseInk(under: lines.enumerated().map { index, line in
      line.strokePoints(isDot: index < dots.count && dots[index])
    })
  }

  private func chooseInk(under lines: [[CGPoint]]) -> PhotoInk {
    let side = 96
    let scale = CGFloat(side) / CANVAS_SIZE
    var covered = Set<Int>()
    for line in lines {
      guard var start = line.first else { continue }
      for end in line {
        let dx = end.x - start.x
        let dy = end.y - start.y
        let steps = max(1, Int(ceil(hypot(dx, dy) / 3)))
        for i in 1...steps {
          let t = CGFloat(i) / CGFloat(steps)
          let x = min(side - 1, max(0, Int((start.x + dx * t) * scale)))
          let y = min(side - 1, max(0, Int((start.y + dy * t) * scale)))
          covered.insert(y * side + x)
        }
        start = end
      }
    }

    guard let context = CGContext(
      data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
      space: CGColorSpace(name: CGColorSpace.sRGB)!,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
    ), let data = context.data else { return .black }
    context.translateBy(x: 0, y: CGFloat(side))
    context.scaleBy(x: scale, y: -scale)
    UIGraphicsPushContext(context)
    photo(in: context)
    UIGraphicsPopContext()

    func linear(_ index: Int) -> Double {
      let value = Double(data.load(fromByteOffset: index, as: UInt8.self))
      return value <= 10 ? value / 3294.6 : pow((value / 255 + 0.055) / 1.055, 2.4)
    }
    var score = 0
    for i in 0..<(side * side) where covered.isEmpty || covered.contains(i) {
      let luminance = 0.2126 * linear(i * 4) + 0.7152 * linear(i * 4 + 1) + 0.0722 * linear(i * 4 + 2)
      if luminance < 0.1 { score -= 1 }
      if luminance > 0.3 { score += 1 }
    }
    return score < 0 ? .white : .black
  }
}
