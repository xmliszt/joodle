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

  /// The pictures for the prints on the strip.
  struct Miniature {
    /// The photo that the pictures were drawn for.
    let source: UIImage
    /// A small copy of `source`.
    let photo: UIImage
    /// The lines alone, for the print that shows the tracing.
    let sketch: CGImage
    /// The lines and their outline alone, for the print that shows the kept photo.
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

  private var strokes: CGPath {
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
    return strokes
  }

  private var format: UIGraphicsImageRendererFormat {
    let format = UIGraphicsImageRendererFormat()
    format.scale = scale
    format.preferredRange = .standard
    return format
  }

  func miniature() -> PhotoFaces.Miniature? {
    guard !Task.isCancelled else { return nil }
    let strokes = strokes, format = format
    func lines(side: CGFloat, width: CGFloat, outlined: Bool) -> CGImage? {
      UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { renderer in
        let context = renderer.cgContext
        context.scaleBy(x: side / CANVAS_SIZE, y: side / CANVAS_SIZE)
        if outlined { context.strokeOutline(of: strokes) }
        context.setStrokeColor(photoAccent.cgColor)
        context.strokeLines(strokes, width: width)
      }.cgImage
    }
    guard let sketch = lines(side: size.sketchSide, width: size.tight ? 7.5 : 6.5, outlined: false),
          let kept = lines(side: size.printSide, width: DRAWING_LINE_WIDTH, outlined: true),
          !Task.isCancelled
    else { return nil }
    let zoom = PhotoBackdropGeometry.effectiveZoom(zoom: position.zoom, rotation: position.rotation)
    // Whole pixels, because a part of a pixel at the edge mixes with the black below the photo.
    let side = min(image.size.width * image.scale, (size.printSide * zoom * scale).rounded(.up))
    let opaque = self.format
    opaque.opaque = true
    opaque.scale = 1
    let photo = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: opaque).image { renderer in
      renderer.cgContext.interpolationQuality = .high
      image.draw(in: CGRect(x: 0, y: 0, width: side, height: side))
    }
    return .init(source: image, photo: photo, sketch: sketch, kept: kept)
  }

  func render() -> PhotoFaces? {
    guard !Task.isCancelled else { return nil }
    let strokes = strokes
    guard !Task.isCancelled else { return nil }
    let format = format
    let mask = UIGraphicsImageRenderer(bounds: square, format: format).image { _ in
      UIColor.white.setStroke()
      let path = UIBezierPath(cgPath: strokes)
      path.lineWidth = DRAWING_LINE_WIDTH
      path.lineJoinStyle = .round
      path.lineCapStyle = .round
      path.stroke()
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
          let full = face(background: .white, alpha: 1, color: photoAccent, outlined: true)
    else { return nil }
    return PhotoFaces(paper: plain, tracing: guide, kept: full)
  }
}
