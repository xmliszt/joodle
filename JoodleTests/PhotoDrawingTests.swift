import Foundation
import ImageIO
import Testing
@testable import Joodle

extension DoodlePhotoTests {
  func drawing(_ link: PhotoLink, lines: [PathData]? = nil) throws -> Data {
    var strokes = lines ?? [line]
    strokes[0].photo = link
    return try JSONEncoder().encode(strokes)
  }

  @Test func aTracingReferenceCannotMakeAPicture() throws {
    #expect(try PhotoDrawing(drawing(PhotoLink(role: .traced))) == nil)
  }

  @Test func thePhotoCheckSkipsPlainLinesAndRecognizesWideJSON() throws {
    let lines = try JSONEncoder().encode(Array(repeating: line, count: 200))
    #expect(!PhotoLink.mayBePresent(in: lines))
    let json = String(decoding: try drawing(kept), as: UTF8.self)
    let wide = try #require(json.data(using: .utf16BigEndian))
    #expect(PhotoLink.read(wide) == kept)
  }

  @Test func thePhotoRotatesAroundItsCenterButTheDrawingStaysPut() throws {
    let bytes = try DoodlePhotoJPEG(square: square(342)).data
    let stroke = PathData(points: [CGPoint(x: 70, y: 40), CGPoint(x: 300, y: 40)])
    let dot = PathData(points: [CGPoint(x: 180, y: 170)])
    let link = PhotoLink(role: .kept, zoom: 2, radians: .pi / 2, dx: 60, ink: .white)
    let picture = try #require(try PhotoDrawing(drawing(link, lines: [stroke, PathData(points: []), dot])))
    let image = try #require(picture.render(jpeg: bytes, pixels: 684, cornerRadius: 80))
    let pixels = try #require(image.dataProvider?.data) as Data
    func value(_ x: Int, _ y: Int, channel: Int = 0) -> UInt8 {
      pixels[y * 2 * image.bytesPerRow + x * 8 + channel]
    }
    #expect(image.width == 684 && image.height == 684)
    #expect(value(0, 0, channel: 3) == 0)
    #expect(value(225, 150) > 240 && value(237, 150) < 15)
    #expect(value(275, 40) > 240 && value(275, 44) < 15)
    #expect(value(180, 170) > 240)
    #expect((105...125).contains(value(180, 173)))
  }

  @Test func theZoomAndVerticalOffsetUseCanvasPoints() throws {
    let context = try #require(CGContext(data: nil, width: 342, height: 342, bitsPerComponent: 8,
      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    context.setFillColor(gray: 1, alpha: 1)
    context.fill(CGRect(x: 0, y: 194, width: 342, height: 12))
    let jpeg = try DoodlePhotoJPEG(square: #require(context.makeImage())).data
    let link = PhotoLink(role: .kept, zoom: 2, dy: 80, ink: .black)
    let picture = try #require(try PhotoDrawing(drawing(link)))
    let image = try #require(picture.render(jpeg: jpeg, pixels: 342, cornerRadius: 0))
    let pixels = try #require(image.dataProvider?.data) as Data
    #expect(pixels[image.bytesPerRow * 194 + 400] > 240)
    #expect(pixels[image.bytesPerRow * 218 + 400] < 15)
  }

  @Test func aDiagonalPhotoCoversTheSquareAtMinimumZoom() throws {
    let link = PhotoLink(role: .kept, radians: .pi / 4, ink: .white)
    let picture = try #require(try PhotoDrawing(drawing(link)))
    let bytes = try DoodlePhotoJPEG(square: square(100)).data
    let image = try #require(picture.render(jpeg: bytes, pixels: 100, cornerRadius: 0))
    let pixels = try #require(image.dataProvider?.data) as Data
    #expect(pixels[image.bytesPerRow * 95 + 4 * 95 + 3] == 255)
  }

  @Test func blackInkHasAWhiteEdgeAndTheImageStaysUpright() throws {
    let link = PhotoLink(role: .kept, ink: .black)
    let dot = PathData(points: [CGPoint(x: 100, y: 100), .zero], isDot: true)
    let picture = try #require(try PhotoDrawing(drawing(link, lines: [dot])))
    let bytes = try DoodlePhotoJPEG(square: square(100)).data
    let image = try #require(picture.render(jpeg: bytes, pixels: 684, cornerRadius: 0))
    let pixels = try #require(image.dataProvider?.data) as Data
    #expect(pixels[image.bytesPerRow * 120 + 800] < 15)
    #expect(pixels[image.bytesPerRow * 129 + 480] < 15)
    #expect(pixels[image.bytesPerRow * 580 + 800] > 240)
    #expect((130...150).contains(pixels[image.bytesPerRow * 206 + 800]))
    #expect(pixels[image.bytesPerRow * 200 + 800] < 15)
    #expect(picture.render(jpeg: Data(), pixels: 96, cornerRadius: 0) == nil)
  }
}
