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
  var frameDuration: Double { Self.duration / Double(frames.count) }

  @concurrent
  static func render(_ source: StickerSource, finish: StickerFinish) async throws -> StickerAnimation {
    try Task.checkCancellation()
    guard source.drawingData.count <= 2_000_000 else { throw Failure.tooComplex }
    let strokes = try JSONDecoder().decode([PathData].self, from: source.drawingData)
    guard strokes.count <= 256, strokes.reduce(0, { $0 + $1.points.count }) <= 24_000
    else { throw Failure.tooComplex }
    let paths = StickerRenderer.paths(for: strokes)
    guard paths.count > 1 || paths.first?.dot == false else { throw Failure.noMovement }
    let box = paths.reduce(CGRect.null) { $0.union($1.path.boundingBoxOfPath) }
    let steps = paths.count == 1 ? 12 : min(12, paths.count)
    var frames = [UIImage]()
    for step in 1...steps {
      try Task.checkCancellation()
      let frame = try autoreleasepool {
        var visible = Array(paths.prefix(step * paths.count / steps))
        if paths.count == 1 && step < steps {
          let line = Path(paths[0].path).trimmedPath(from: 0, to: CGFloat(step) / CGFloat(steps))
          visible = [(line.cgPath, false)]
        }
        let renderer = try StickerRenderer(paths: visible, inkColor: source.ink, drawingBounds: box)
        return renderer.image(for: finish)
      }
      frames.append(frame)
    }
    while true {
      try Task.checkCancellation()
      let png = try encode(frames)
      try Task.checkCancellation()
      if png.count < 500_000 {
        return StickerAnimation(finish: finish, frames: frames, png: png)
      }
      guard frames.count > 2 else { throw Failure.tooComplex }
      let last = frames.count - 1
      frames = frames.enumerated().compactMap { index, frame in
        index.isMultiple(of: 2) || index == last ? frame : nil
      }
    }
  }

  private static func encode(_ frames: [UIImage]) throws -> Data {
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
    return buffer as Data
  }
}
