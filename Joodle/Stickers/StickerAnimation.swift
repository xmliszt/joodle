import SwiftUI
import UniformTypeIdentifiers

@globalActor
actor StickerAnimationRenderer {
  static let shared = StickerAnimationRenderer()
}

struct StickerAnimation {
  enum Failure: Error {
    case tooComplex, noMovement, encoding
  }

  let finish: StickerFinish
  let frameCount: Int
  let png: Data
  private static let duration = 1.8
  static let maximumStrokes = 36

  func nextFrameDeadline(
    after index: Int, scheduled: ContinuousClock.Instant?, now: ContinuousClock.Instant
  ) -> ContinuousClock.Instant {
    let interval = Duration.seconds(Self.delay(at: index, count: frameCount))
    guard let scheduled, now - scheduled < interval / 2 else { return now + interval }
    return scheduled + interval
  }

  private static func delay(at index: Int, count: Int) -> Double {
    index == count - 1 ? 1.2 : duration / Double(count)
  }

  actor Playback {
    private let source: CGImageSource

    init?(_ animation: StickerAnimation) {
      guard let source = CGImageSourceCreateWithData(animation.png as CFData, nil) else { return nil }
      self.source = source
    }

    func frame(at index: Int) -> UIImage? {
      let options = [kCGImageSourceShouldCacheImmediately: true] as CFDictionary
      guard !Task.isCancelled, let image = CGImageSourceCreateImageAtIndex(source, index, options) else { return nil }
      return UIImage(cgImage: image)
    }
  }

  @StickerAnimationRenderer
  static func render(_ source: StickerSource, finish: StickerFinish, byteLimit: Int = 500_000) throws -> StickerAnimation {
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
    if let fullSize = try encode(frames, limit: limit) {
      return StickerAnimation(finish: finish, frameCount: frames.count, png: fullSize)
    }

    let bounds = CGRect(x: 0, y: 0, width: 300, height: 300)
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    format.preferredRange = .standard
    let renderer = UIGraphicsImageRenderer(bounds: bounds, format: format)
    for index in frames.indices {
      try Task.checkCancellation()
      let image = frames[index]
      frames[index] = autoreleasepool {
        renderer.image { context in
          context.cgContext.interpolationQuality = .high
          image.draw(in: bounds)
        }
      }
    }
    guard let smaller = try encode(frames, limit: limit) else { throw Failure.tooComplex }
    return StickerAnimation(finish: finish, frameCount: frames.count, png: smaller)
  }

  private static func encode(_ frames: [UIImage], limit: Int) throws -> Data? {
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
      CGImageDestinationAddImage(destination, image, [
        kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGDelayTime: delay(at: index, count: frames.count)]
      ] as CFDictionary)
    }
    guard CGImageDestinationFinalize(destination) else { throw Failure.encoding }
    try Task.checkCancellation()
    guard buffer.length < limit else { return nil }
    return buffer as Data
  }
}
