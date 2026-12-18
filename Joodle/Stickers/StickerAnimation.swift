import SwiftUI
import UniformTypeIdentifiers

struct StickerAnimation {
  enum Failure: Error {
    case tooComplex, noMovement, encoding
  }

  let finish: StickerFinish
  let frames: [UIImage]
  let png: Data
  private static let duration = 1.8
  static let maximumStrokes = 36
  var frameDuration: Double { Self.duration / Double(frames.count) }

  @concurrent
  static func render(_ source: StickerSource, finish: StickerFinish, byteLimit: Int = 500_000) async throws -> StickerAnimation {
    try Task.checkCancellation()
    guard source.drawingData.count <= 2_000_000 else { throw Failure.tooComplex }
    let strokes = try JSONDecoder().decode([PathData].self, from: source.drawingData)
    guard strokes.count <= maximumStrokes, strokes.reduce(0, { $0 + $1.points.count }) <= 24_000
    else { throw Failure.tooComplex }
    let paths = StickerRenderer.paths(for: strokes)
    guard paths.count > 1 || paths.first?.dot == false else { throw Failure.noMovement }
    let box = paths.reduce(CGRect.null) { $0.union($1.path.boundingBoxOfPath) }
    let steps = paths.count == 1 ? 12 : paths.count
    var frames = [UIImage]()
    for step in 1...steps {
      try Task.checkCancellation()
      let frame = try autoreleasepool {
        var visible = Array(paths.prefix(step))
        if paths.count == 1 && step < steps {
          let line = Path(paths[0].path).trimmedPath(from: 0, to: CGFloat(step) / CGFloat(steps))
          visible = [(line.cgPath, false)]
        }
        return try StickerRenderer.frame(paths: visible, inkColor: source.ink, drawingBounds: box, finish: finish)
      }
      frames.append(frame)
    }
    let limit = min(byteLimit, 500_000)
    let fullSize = try encode(frames)
    if fullSize.count < limit {
      return StickerAnimation(finish: finish, frames: frames, png: fullSize)
    }

    let bounds = CGRect(x: 0, y: 0, width: 300, height: 300)
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    format.preferredRange = .standard
    let renderer = UIGraphicsImageRenderer(bounds: bounds, format: format)
    for index in frames.indices {
      try Task.checkCancellation()
      let image = frames[index]
      frames[index] = renderer.image { context in
        context.cgContext.interpolationQuality = .high
        image.draw(in: bounds)
      }
    }
    let smaller = try encode(frames)
    guard smaller.count < limit else { throw Failure.tooComplex }
    return StickerAnimation(finish: finish, frames: frames, png: smaller)
  }

  private static func encode(_ frames: [UIImage]) throws -> Data {
    try Task.checkCancellation()
    let buffer = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(buffer, UTType.png.identifier as CFString, frames.count, nil)
    else { throw Failure.encoding }
    CGImageDestinationSetProperties(destination, [
      kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGLoopCount: 0]
    ] as CFDictionary)
    for (index, frame) in frames.enumerated() {
      try Task.checkCancellation()
      guard let image = frame.cgImage else { throw Failure.encoding }
      let delay = index == frames.count - 1 ? 1.2 : duration / Double(frames.count)
      CGImageDestinationAddImage(destination, image, [
        kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGDelayTime: delay]
      ] as CFDictionary)
    }
    guard CGImageDestinationFinalize(destination) else { throw Failure.encoding }
    try Task.checkCancellation()
    return buffer as Data
  }
}
