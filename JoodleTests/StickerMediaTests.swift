import AVFoundation
import Testing
import UIKit
import UniformTypeIdentifiers
@testable import Joodle

@MainActor
struct StickerMediaTests {
  private func animation(reduced: Bool = false) async throws -> StickerAnimation {
    let lines = [0, 300, 150].map { y in
      PathData(points: [CGPoint(x: 0, y: y), CGPoint(x: 300, y: y)])
    }
    let doodle = Doodle(drawingData: try JSONEncoder().encode(lines))
    let source = try #require(StickerSource(doodles: [doodle], index: 0, ink: .black, style: .light))
    let full = try await StickerAnimation.render(source, finish: .original)
    guard reduced else { return full }
    return try await StickerAnimation.render(source, finish: .original, byteLimit: full.png.count)
  }

  private func red(_ image: CGImage, at y: Int) throws -> UInt8 {
    let pixel = try #require(image.cropping(to: CGRect(x: 204, y: y, width: 1, height: 1)))
    let context = try #require(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8,
      bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
    return try #require(context.data).load(as: UInt8.self)
  }

  @Test func videoKeepsStrokeOrderTimingAndOriginalAttachmentOwnership() async throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? files.removeItem(at: root) }
    let store = try StickerCollection(container: root)
    let sticker = SavedSticker(finish: .original, number: 1)
    let data = try await animation().png
    let url = store.url(for: sticker)
    try data.write(to: url)
    let frames = try await StickerFrameDecoder().frames(for: url)
    #expect(frames.count == 3)
    for (frame, delayMs) in zip(frames, [600, 600, 1200]) {
      #expect((.milliseconds(delayMs - 2)...Duration.milliseconds(delayMs + 2)).contains(frame.delay))
    }
    #expect(frames.reduce(0) { $0 + ($1.image.cgImage?.bytesPerRow ?? 0) * Int($1.image.size.height) } <= 2_097_152)
    let share = try await StickerShare.prepare(sticker, from: store, animated: true, temporaryDirectory: root)
    let other = try await StickerShare.prepare(sticker, from: store, animated: true, temporaryDirectory: root)
    #expect(other.url != share.url)
    #expect(try Data(contentsOf: url) == data)
    try files.removeItem(at: url)
    let controller = share.activityController { _ in }
    #expect(share.activityViewController(controller, dataTypeIdentifierForActivityType: nil) == UTType.mpeg4Movie.identifier)
    let item = try #require(share.activityViewController(controller, itemForActivityType: .copyToPasteboard) as? URL)
    #expect(item.lastPathComponent == "Joodle.mp4")
    share.dismissIfUnused()
    other.dismissIfUnused()
    #expect(!files.fileExists(atPath: other.url.path))
    let asset = AVURLAsset(url: item)
    #expect(try await asset.load(.isPlayable))
    #expect(try await asset.loadTracks(withMediaType: .audio).isEmpty)
    #expect(try await asset.loadTracks(withMediaType: .video).count == 1)
    #expect(abs(try await asset.load(.duration).seconds - 2.4) < 0.01)
    let generator = AVAssetImageGenerator(asset: asset)
    generator.requestedTimeToleranceBefore = .zero
    generator.requestedTimeToleranceAfter = .zero
    for (index, seconds) in [0.1, 0.7, 1.3, 2.3].enumerated() {
      let (image, _) = try await generator.image(at: CMTime(seconds: seconds, preferredTimescale: 600))
      #expect(try red(image, at: 31) < 50)
      #expect(try (red(image, at: 377) < 50) == (index >= 1))
      #expect(try (red(image, at: 204) < 50) == (index >= 2))
      #expect(try (90...190).contains(red(image, at: 86)))
    }
    controller.completionWithItemsHandler?(.copyToPasteboard, false, nil, nil)
    #expect(!files.fileExists(atPath: item.path))
  }

  @Test(arguments: [300, 408])
  func savedAnimationUsesSurfaceBackedFramesAtNativeSize(side: Int) async throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? files.removeItem(at: root) }
    let store = try StickerCollection(container: root)
    let sticker = SavedSticker(finish: .original, number: 1)
    let data = try await animation(reduced: side == 300).png
    try data.write(to: store.url(for: sticker))
    let pack = try await StickerPack().refreshed(from: store)
    let share = try await StickerShare.prepare(sticker, from: store, animated: pack.isAnimated(sticker),
      temporaryDirectory: root) { buffer in
        #expect(CVPixelBufferGetIOSurface(buffer) != nil)
        #expect(CVPixelBufferGetWidth(buffer) == side)
        #expect(CVPixelBufferGetHeight(buffer) == side)
    }
    defer { share.finish() }
    let asset = AVURLAsset(url: share.url)
    #expect(try await asset.load(.isPlayable))
    #expect(abs(try await asset.load(.duration).seconds - 2.4) < 0.01)
  }

  @Test func failedAndCancelledExportsLeaveNoAttachmentAndAllowRetry() async throws {
    let files = FileManager.default
    let root = files.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? files.removeItem(at: root) }
    let store = try StickerCollection(container: root)
    let sticker = SavedSticker(finish: .original, number: 1)
    let url = store.url(for: sticker)
    try Data("broken".utf8).write(to: url)
    await #expect(throws: CocoaError.self) {
      try await StickerShare.prepare(sticker, from: store, animated: true, temporaryDirectory: root)
    }
    let data = try await animation().png
    try data.write(to: url)
    let task = Task { try await StickerShare.prepare(sticker, from: store, animated: true, temporaryDirectory: root) }
    task.cancel()
    await #expect(throws: CancellationError.self) { try await task.value }
    #expect(try files.contentsOfDirectory(atPath: root.appending(path: "JoodleStickerShares").path).isEmpty)
    let writing = Task {
      try await StickerShare.prepare(sticker, from: store, animated: true, temporaryDirectory: root) { _ in
        withUnsafeCurrentTask { $0?.cancel() }
      }
    }
    await #expect(throws: CancellationError.self) { try await writing.value }
    #expect(try files.contentsOfDirectory(atPath: root.appending(path: "JoodleStickerShares").path).isEmpty)
    #expect(try Data(contentsOf: url) == data)
    let retry = try await StickerShare.prepare(sticker, from: store, animated: true, temporaryDirectory: root)
    #expect(try await AVURLAsset(url: retry.url).load(.isPlayable))
    retry.finish()
    let still = try #require(UIImage(data: data)?.pngData())
    try still.write(to: url)
    let png = try await StickerShare.prepare(sticker, from: store, animated: false, temporaryDirectory: root)
    #expect(png.url.lastPathComponent == "Joodle.png")
    #expect(try Data(contentsOf: png.url) == still)
    png.finish()
  }
}
