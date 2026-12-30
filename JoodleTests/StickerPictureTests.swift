import SwiftData
import SwiftUI
import Testing
@testable import Joodle

struct StickerPictureTests {
  private let corner = [PathData(points: [CGPoint(x: 20, y: 60), CGPoint(x: 50, y: 60)])]
  private let crossing = [
    PathData(points: [CGPoint(x: 40, y: 171), CGPoint(x: 300, y: 171)]),
    PathData(points: [CGPoint(x: 171, y: 40), CGPoint(x: 171, y: 300)]),
    PathData(points: [CGPoint(x: 250, y: 250)]),
  ]

  private func source(_ lines: [PathData], photo link: PhotoLink? = PhotoLink(role: .kept, ink: .black)) throws -> StickerSource {
    var lines = lines
    lines[0].photo = link
    let doodle = Doodle(drawingData: try JSONEncoder().encode(lines))
    return try #require(StickerSource(doodles: [doodle], index: 0, ink: .blue))
  }

  private func image(color: (_ x: Int, _ y: Int) -> UInt32) throws -> CGImage {
    let side = 408
    var pixels = (0..<(side * side)).map { color($0 % side, $0 / side) | 0xff00_0000 }
    return try pixels.withUnsafeMutableBytes { memory in
      let context = try #require(CGContext(data: memory.baseAddress, width: side, height: side, bitsPerComponent: 8,
        bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
      return try #require(context.makeImage())
    }
  }

  private func jpeg(_ image: CGImage) throws -> Data { try DoodlePhotoJPEG(square: image).data }

  /// Red on top and blue below.
  private func twoColors() throws -> Data { try jpeg(image { _, y in y < 204 ? 0x0000d0 : 0xd00000 }) }

  private func pixels(_ image: CGImage) throws -> [UInt8] {
    let context = try #require(CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
      bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    let data = try #require(context.data?.assumingMemoryBound(to: UInt8.self))
    return Array(UnsafeBufferPointer(start: data, count: image.width * image.height * 4))
  }

  private func pixel(_ image: UIImage, x: Int, y: Int) throws -> [UInt8] {
    try #require(image.cgImage).pixel(atX: x, y: y)
  }

  @Test(arguments: StickerFinish.allCases)
  func keepsTheWholeSquareAroundALineInTheCorner(finish: StickerFinish) async throws {
    let previews = try await StickerPreviews.render(source(corner), photo: twoColors())
    let image = try #require(previews.images[finish])
    for (x, y) in [(14, 204), (204, 14), (393, 204), (204, 391)] {
      #expect(try pixel(image, x: x, y: y)[3] == 255, "\(x), \(y)")
    }
    for (x, y) in [(13, 13), (394, 13), (4, 204)] {
      #expect(try pixel(image, x: x, y: y)[3] == 0, "\(x), \(y)")
    }
    let top = try pixel(image, x: 330, y: 183), bottom = try pixel(image, x: 330, y: 219)
    #expect(top[0] > top[2] && bottom[2] > bottom[0])
  }

  @Test func outlineBorderIsFourteenPixels() async throws {
    let previews = try await StickerPreviews.render(source(corner), photo: twoColors())
    let image = try #require(previews.images[.outline])
    #expect(try pixel(image, x: 11, y: 150)[3] == 0)
    #expect(try pixel(image, x: 12, y: 150) == [255, 255, 255, 255])
    #expect(try pixel(image, x: 25, y: 150) == [255, 255, 255, 255])
    #expect(try pixel(image, x: 26, y: 150)[2] < 60)
  }

  @Test func eachFinishKeepsItsLookOnAPhoto() async throws {
    let previews = try await StickerPreviews.render(source(corner), photo: jpeg(image { _, _ in 0x646e96 }))
    func color(_ finish: StickerFinish, _ x: Int, _ y: Int) throws -> [Int] {
      try pixel(#require(previews.images[finish]), x: x, y: y).map(Int.init)
    }
    func warmth(_ color: [Int]) -> Int { color[0] - color[2] }
    let photo = try color(.outline, 204, 300)

    #expect(try color(.comic, 204, 19) == [255, 219, 64, 255])
    #expect(try color(.comic, 204, 396) == [39, 22, 41, 255])
    #expect(try warmth(color(.comic, 205, 204)) > warmth(photo) + 10)
    #expect(try color(.comic, 201, 199)[2] < color(.comic, 205, 204)[2] - 30)

    #expect(try warmth(color(.puffy, 204, 388)) > 120)
    #expect(try color(.puffy, 120, 60)[2] > photo[2] + 40)
    #expect(try warmth(color(.puffy, 204, 370)) > warmth(photo) + 20)

    #expect(try color(.shiny, 60, 19) != [255, 255, 255, 255])
    #expect(try color(.shiny, 100, 300)[2] > photo[2] + 40)
    #expect(try color(.shiny, 183, 175)[0] > Int(pixel(previews.foil, x: 183, y: 175)[0]) + 30)
  }

  @Test func drawsTheLinesAsOnTheFinishedPicture() async throws {
    let source = try source(crossing), photo = try twoColors()
    let picture = try #require(PhotoDrawing(source.drawingData)?.render(jpeg: photo, pixels: 384, cornerRadius: 0))
    let sticker = try #require(try await StickerPreviews.render(source, photo: photo).images[.original]?.cgImage)
    let inside = CGRect(x: 100, y: 100, width: 250, height: 250)
    let shown = try pixels(#require(sticker.cropping(to: inside)))
    let expected = try pixels(#require(picture.cropping(to: inside.offsetBy(dx: -12, dy: -12))))
    #expect(zip(shown, expected).allSatisfy { abs(Int($0) - Int($1)) <= 8 })
  }

  @Test(arguments: [nil, Data([0])])
  func aMissingOrBrokenPhotoLeavesTheStickerOfTheLines(photo: Data?) async throws {
    let missing = try await StickerPreviews.render(source(crossing), photo: photo)
    let plain = try await StickerPreviews.render(source(crossing, photo: nil))
    #expect(!missing.holdsPhoto)
    for finish in StickerFinish.allCases {
      #expect(missing.images[finish]?.pngData() == plain.images[finish]?.pngData())
    }
  }

  @Test func onlyAKeptPhotoReachesASticker() async throws {
    let store = try DoodlePhotoTests().store()
    let context = ModelContext(store)
    let photo = try twoColors()
    let kept = PhotoLink(role: .kept, ink: .black), traced = PhotoLink(role: .traced)
    for link in [kept, traced] {
      context.insert(DoodlePhoto(photoID: link.photoID, imageData: photo, createdAt: .now, role: link.role.rawValue))
    }
    try context.save()
    #expect(try await source(corner, photo: kept).photo(in: store) == photo)
    #expect(try await source(corner, photo: traced).photo(in: store) == nil)
    #expect(try await !StickerPreviews.render(source(corner, photo: traced), photo: photo).holdsPhoto)
  }

  @Test func anOriginalPhotoHasNoContrastEdge() {
    let black = Color.black.resolve(in: EnvironmentValues())
    #expect(StickerPreview.edge(ink: black, holdsPhoto: false, dark: true) == .white)
    #expect(StickerPreview.edge(ink: black, holdsPhoto: true, dark: true) == .clear)
  }
}
