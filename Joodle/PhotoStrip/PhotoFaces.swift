import SwiftUI
import UIKit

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
    /// The shade of `accent` for lines on the photo.
    let photoAccent: UIColor
    var scale: CGFloat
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

  func render() -> PhotoFaces? {
    guard !Task.isCancelled else { return nil }
    let strokes = CGMutablePath()
    for (index, path) in lines.enumerated() {
      let dot = index < dots.count && dots[index]
      let line = wiggle.map {
        WigglyStroke.path(points: path.strokePoints(isDot: dot), isDot: dot, frame: $0)
      } ?? path
      if dot {
        strokes.addDot(at: CGPoint(x: line.boundingRect.midX, y: line.boundingRect.midY))
      } else {
        strokes.addPath(line.cgPath)
      }
    }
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
    func face(background: UIColor, alpha: CGFloat, color: UIColor, outlined: Bool = false) -> CGImage? {
      guard !Task.isCancelled else { return nil }
      return renderer.image { renderer in
        let context = renderer.cgContext
        background.setFill()
        context.fill(square)
        if alpha > 0 { photo(in: context, opacity: alpha) }
        if outlined { context.strokeOutline(of: strokes) }
        mask.withTintColor(color, renderingMode: .alwaysOriginal).draw(in: square)
      }.cgImage
    }
    guard let plain = face(background: paper, alpha: 0, color: accent),
          let guide = face(background: .white, alpha: 0.3, color: photoAccent),
          let full = face(background: .white, alpha: 1, color: photoAccent, outlined: true),
          let sketchImage = sketch.cgImage
    else { return nil }
    let printSize = CGSize(width: size.printSide, height: size.printSide)
    let preview = UIGraphicsImageRenderer(size: printSize, format: format).image { _ in
      UIImage(cgImage: full).draw(in: CGRect(origin: .zero, size: printSize))
    }
    guard let thumbnail = preview.cgImage else { return nil }
    return PhotoFaces(paper: plain, tracing: guide, kept: full,
                      miniature: .init(sketch: sketchImage, kept: thumbnail))
  }
}
