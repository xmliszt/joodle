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
  let strokeCount: Int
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
  static func render(
    _ source: StickerSource, photo: Data? = nil, finish: StickerFinish, byteLimit: Int = 500_000
  ) throws -> StickerAnimation {
    try render(StickerRenderer.Drawing(source, photo: photo, animationOnly: true), finish: finish, byteLimit: byteLimit)
  }

  @StickerAnimationRenderer
  static func render(_ drawing: StickerRenderer.Drawing, finish: StickerFinish, byteLimit: Int = 500_000) throws -> StickerAnimation {
    try Task.checkCancellation()
    guard drawing.supportsAnimation else { throw Failure.tooComplex }
    let paths = drawing.paths
    guard paths.count > 1 || paths.first?.dot == false else { throw Failure.noMovement }
    let box = paths.reduce(CGRect.null) { $0.union($1.path.boundingBoxOfPath) }
    let steps = paths.count == 1 ? 12 : paths.count
    let backdrop = drawing.picture?.backdrop(for: finish)
    var frames = [UIImage]()
    for step in 1...steps {
      try Task.checkCancellation()
      let frame = try autoreleasepool {
        var visible = Array(paths.prefix(step))
        if paths.count == 1 && step < steps {
          let line = Path(paths[0].path).trimmedPath(from: 0, to: CGFloat(step) / CGFloat(steps))
          visible = [(line.cgPath, false)]
        }
        if let picture = drawing.picture, let backdrop {
          return picture.image(for: finish, lines: visible, on: backdrop)
        }
        return try StickerRenderer.frame(paths: visible, inkColor: drawing.ink, drawingBounds: box, finish: finish)
      }
      frames.append(frame)
    }
    let limit = min(byteLimit, 500_000)
    let encodeFrames = drawing.picture == nil ? encode : encodePicture
    if let fullSize = try encodeFrames(frames, limit) {
      return StickerAnimation(finish: finish, strokeCount: paths.count, frameCount: frames.count, png: fullSize)
    }

    for index in frames.indices {
      try Task.checkCancellation()
      frames[index] = autoreleasepool { StickerRenderer.reduced(frames[index]) }
    }
    guard let smaller = try encodeFrames(frames, limit) else { throw Failure.tooComplex }
    return StickerAnimation(finish: finish, strokeCount: paths.count, frameCount: frames.count, png: smaller)
  }

  private static func encodePicture(_ frames: [UIImage], limit: Int) throws -> Data? {
    let images = frames.enumerated().compactMap { index, frame in
      frame.cgImage.map { (image: $0, delay: delay(at: index, count: frames.count)) }
    }
    guard let png = try PictureAnimation.encode(images) else { throw Failure.encoding }
    return png.count < limit ? png : nil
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
