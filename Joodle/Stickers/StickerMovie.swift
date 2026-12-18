import AVFoundation
import ImageIO

struct StickerMovie {
  private let source: CGImageSource
  let delays: [Double]
  let side: Int

  init(data: Data) throws {
    guard data.count < 500_000, let source = CGImageSourceCreateWithData(data as CFData, nil),
      CGImageSourceGetStatus(source) == .statusComplete,
      (2...StickerAnimation.maximumStrokes).contains(CGImageSourceGetCount(source))
    else { throw CocoaError(.fileReadCorruptFile) }
    self.source = source
    guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
      let side = properties[kCGImagePropertyPixelWidth as String] as? Int,
      properties[kCGImagePropertyPixelHeight as String] as? Int == side,
      side == StickerRenderer.side || side == 300
    else { throw CocoaError(.fileReadCorruptFile) }
    self.side = side
    delays = try (0..<CGImageSourceGetCount(source)).map { index in
      guard let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [String: Any],
        let png = properties[kCGImagePropertyPNGDictionary as String] as? [String: Any],
        let delay = (png[kCGImagePropertyAPNGUnclampedDelayTime as String]
          ?? png[kCGImagePropertyAPNGDelayTime as String]) as? Double,
        (0.01...10).contains(delay)
      else { throw CocoaError(.fileReadCorruptFile) }
      return delay
    }
  }

  func frame(at index: Int) throws -> CGImage {
    try Task.checkCancellation()
    guard let frame = CGImageSourceCreateImageAtIndex(source, index, [
      kCGImageSourceShouldCacheImmediately: true
    ] as CFDictionary), frame.width == side, frame.height == side,
      CGImageSourceGetStatusAtIndex(source, index) == .statusComplete
    else { throw CocoaError(.fileReadCorruptFile) }
    return frame
  }

  @concurrent
  static func write(_ data: Data, to url: URL, didAppend: @Sendable (CVPixelBuffer) -> Void) async throws {
    try Task.checkCancellation()
    let movie = try StickerMovie(data: data)
    let writer = try AVAssetWriter(outputURL: url, fileType: .mp4)
    func failure(at stage: StaticString) -> Error {
      let error = writer.error ?? CocoaError(.fileWriteUnknown)
      StickerShare.logFailure(error, at: stage)
      return error
    }
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
      AVVideoCodecKey: AVVideoCodecType.h264,
      AVVideoWidthKey: movie.side,
      AVVideoHeightKey: movie.side,
      AVVideoCompressionPropertiesKey: [AVVideoAllowFrameReorderingKey: false]
    ])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
      kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
      kCVPixelBufferWidthKey as String: movie.side,
      kCVPixelBufferHeightKey as String: movie.side,
      kCVPixelBufferCGBitmapContextCompatibilityKey as String: true,
      kCVPixelBufferIOSurfacePropertiesKey as String: [:]
    ])
    guard writer.canAdd(input) else { throw failure(at: "input") }
    writer.add(input)
    guard writer.startWriting() else { throw failure(at: "start") }
    defer { if writer.status == .writing { writer.cancelWriting() } }
    writer.startSession(atSourceTime: .zero)
    guard let pool = adaptor.pixelBufferPool else { throw failure(at: "pool") }
    var time = CMTime.zero
    for (index, delay) in movie.delays.enumerated() {
      let deadline = ContinuousClock.now + .seconds(5)
      while !input.isReadyForMoreMediaData {
        guard writer.status == .writing, ContinuousClock.now < deadline
        else { throw failure(at: "ready") }
        try await Task.sleep(for: .milliseconds(5))
      }
      let duration = CMTime(seconds: delay, preferredTimescale: 60_000)
      let (sample, buffer) = try autoreleasepool {
        let buffer = try movie.pixelBuffer(at: index, from: pool)
        let timing = CMSampleTimingInfo(duration: duration, presentationTimeStamp: time, decodeTimeStamp: .invalid)
        do {
          let sample = try CMSampleBuffer(imageBuffer: buffer, formatDescription: CMVideoFormatDescription(imageBuffer: buffer),
            sampleTiming: timing)
          return (sample, buffer)
        } catch {
          StickerShare.logFailure(error, at: "sample")
          throw error
        }
      }
      guard input.append(sample) else { throw failure(at: "append") }
      didAppend(buffer)
      try Task.checkCancellation()
      time = time + duration
    }
    writer.endSession(atSourceTime: time)
    input.markAsFinished()
    await writer.finishWriting()
    try Task.checkCancellation()
    guard writer.status == .completed else { throw failure(at: "finish") }
  }

  private func pixelBuffer(at index: Int, from pool: CVPixelBufferPool) throws -> CVPixelBuffer {
    var buffer: CVPixelBuffer?
    let allocation = CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
    guard allocation == kCVReturnSuccess, let buffer else {
      StickerShare.logFailure(allocation, at: "allocate")
      throw CocoaError(.fileWriteUnknown)
    }
    let lock = CVPixelBufferLockBaseAddress(buffer, [])
    guard lock == kCVReturnSuccess else {
      StickerShare.logFailure(lock, at: "lock")
      throw CocoaError(.fileWriteUnknown)
    }
    defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
    guard let base = CVPixelBufferGetBaseAddress(buffer),
      let context = CGContext(data: base, width: side, height: side, bitsPerComponent: 8,
        bytesPerRow: CVPixelBufferGetBytesPerRow(buffer), space: CGColorSpaceCreateDeviceRGB(),
        bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)
    else {
      let error = CocoaError(.fileWriteUnknown)
      StickerShare.logFailure(error, at: "context")
      throw error
    }
    let bounds = CGRect(x: 0, y: 0, width: side, height: side)
    context.setFillColor(gray: 0.55, alpha: 1)
    context.fill(bounds)
    context.draw(try frame(at: index), in: bounds)
    return buffer
  }
}
