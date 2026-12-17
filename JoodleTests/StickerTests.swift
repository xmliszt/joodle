import Messages
import Testing
import UIKit
@testable import Joodle

struct StickerTests {
  private func renderer() throws -> StickerRenderer {
    let strokes = [
      PathData(points: [
        CGPoint(x: 10, y: 10), CGPoint(x: 310, y: 10),
        CGPoint(x: 310, y: 310), CGPoint(x: 10, y: 310), CGPoint(x: 10, y: 10),
      ]),
      PathData(points: [CGPoint(x: 160, y: 85)]),
    ]
    return try StickerRenderer(drawingData: JSONEncoder().encode(strokes))
  }

  private func alpha(_ image: UIImage, x: Int, y: Int) throws -> UInt8 {
    let pixels = try #require(image.cgImage)
    let pixel = try #require(pixels.cropping(to: CGRect(x: x, y: y, width: 1, height: 1)))
    let context = try #require(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8,
      bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.draw(pixel, in: CGRect(x: 0, y: 0, width: 1, height: 1))
    return try #require(context.data).load(fromByteOffset: 3, as: UInt8.self)
  }

  @Test func preservesOrientationAndTransparency() throws {
    let renderer = try renderer()
    let original = renderer.image(for: .original)
    #expect(try alpha(original, x: 204, y: 117) == 255)
    #expect(try alpha(original, x: 204, y: 291) == 0)
    #expect(try alpha(original, x: 204, y: 204) == 0)
    for finish in StickerFinish.allCases where finish != .original {
      let image = renderer.image(for: finish)
      #expect(try alpha(image, x: 204, y: 204) == 255)
      #expect(try alpha(image, x: 0, y: 0) == 0)
    }
  }

  @Test func fiveDistinctStillStickersAreAcceptedByMessages() throws {
    let renderer = try renderer()
    let container = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: container) }
    let store = try StickerCollection(container: container)
    #expect(try store.stickers().isEmpty)
    var files = Set<Data>()
    for finish in StickerFinish.allCases {
      let saved = try store.add(renderer.image(for: finish), finish: finish)
      let url = store.url(for: saved)
      let data = try Data(contentsOf: url)
      #expect(data.count < 500_000)
      #expect(UIImage(data: data)?.size == CGSize(width: 408, height: 408))
      let sticker = try MSSticker(contentsOfFileURL: url, localizedDescription: finish.label)
      #expect(sticker.localizedDescription.count <= 150)
      files.insert(data)
    }
    #expect(files.count == 5)
    #expect(try store.stickers().count == 5)
    #expect(try FileManager.default.contentsOfDirectory(atPath: store.directory.path).count == 5)
    #expect(renderer.image(for: .shiny, reflection: 0.3).pngData() != renderer.image(for: .shiny).pngData())
  }

  @Test func failuresAndRemovalPreserveOtherStickers() throws {
    let container = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: container) }
    let store = try StickerCollection(container: container)
    let image = try renderer().image(for: .original)
    let first = try store.add(image, finish: .original)
    let second = try store.add(image, finish: .original)
    try store.remove(second)
    #expect(throws: (any Error).self) { try store.remove(second) }
    #expect(throws: (any Error).self) { try store.add(UIImage(), finish: .comic) }
    #expect(throws: (any Error).self) { try StickerCollection(container: nil) }
    #expect(try store.stickers().map(\.id) == [first.id])
    #expect(try Data(contentsOf: store.url(for: first)) == image.pngData())
  }

  @Test func rejectsEmptyAndCorruptDrawings() {
    for input in ["[]", "[{\"points\":[] }]", "invalid"] {
      #expect(throws: (any Error).self) { try StickerRenderer(drawingData: Data(input.utf8)) }
    }
  }
}
