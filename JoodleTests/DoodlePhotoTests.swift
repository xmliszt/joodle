import ImageIO
import SwiftData
import Testing
import UniformTypeIdentifiers
@testable import Joodle

struct DoodlePhotoTests {
  let day: CalendarDate = "2026-12-22"
  let line = PathData(points: [.zero, CGPoint(x: 31, y: 16)])
  let kept = PhotoLink(role: .kept, zoom: 1.1, radians: .pi / 4, dx: 3, dy: -2)

  func store() throws -> ModelContainer {
    let config = ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
    return try ModelContainer(for: DayEntry.self, DayMood.self, DoodlePhoto.self, configurations: config)
  }

  func square(_ side: Int, height: Int? = nil) throws -> CGImage {
    let context = try #require(CGContext(data: nil, width: side, height: height ?? side, bitsPerComponent: 8,
      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    context.setFillColor(gray: 0, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: side, height: side))
    context.setFillColor(gray: 1, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: side, height: side / 2))
    return try #require(context.makeImage())
  }

  @Test(arguments: [(32, 32), (2049, 2048)])
  func storesAnUntaggedSquareWithoutEnlargement(size: (Int, Int)) throws {
    let data = try DoodlePhotoJPEG(square: square(size.0)).data
    let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
    #expect(CGImageSourceGetType(source) == UTType.jpeg.identifier as CFString)
    let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    #expect(image.width == size.1 && image.height == size.1)
    let sample = try #require(CGContext(data: nil, width: 16, height: 16, bitsPerComponent: 8,
      bytesPerRow: 16, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
    sample.draw(image, in: CGRect(x: 0, y: 0, width: 16, height: 16))
    let pixels = try Data(bytes: #require(sample.data), count: 256)
    #expect(pixels[4 * 16 + 8] < 20)
    #expect(pixels[12 * 16 + 8] > 235)
    let tags = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any])
    #expect(tags[kCGImagePropertyGPSDictionary as String] == nil)
    #expect(tags[kCGImagePropertyTIFFDictionary as String] == nil)
  }

  @Test func rejectsAnUncroppedImage() throws {
    let image = try square(8, height: 12)
    #expect(throws: CocoaError.self) { try DoodlePhotoJPEG(square: image) }
  }

  @Test func aMissingPhotoNeverBorrowsPixelsFromAnotherDrawingOrRole() throws {
    let context = ModelContext(try store())
    var stroke = line
    stroke.photo = kept
    let bytes = try JSONEncoder().encode([stroke])
    let jpeg = try DoodlePhotoJPEG(square: square(12)).data
    for (id, role, data) in [(UUID(), "kept", jpeg), (kept.photoID, "other", jpeg),
                             (kept.photoID, "traced", jpeg), (kept.photoID, "kept", Data([0]))] {
      let row = DoodlePhoto(photoID: id, imageData: data, createdAt: .now, role: role)
      context.insert(row)
      #expect(try DoodlePhoto.resolve(bytes, in: context) == nil)
      context.delete(row)
    }
  }

  @Test func aLinkWithTheInkOfATestBuildReadsAsBefore() throws {
    let bytes = try drawing(kept)
    var strokes = try #require(try JSONSerialization.jsonObject(with: bytes) as? [[String: Any]])
    var link = try #require(strokes[0]["photo"] as? [String: Any])
    link["ink"] = "white"
    strokes[0]["photo"] = link
    #expect(PhotoLink.read(try JSONSerialization.data(withJSONObject: strokes)) == kept)
  }

  @Test func anInvalidLinkLeavesTheLinesReadable() throws {
    var stroke = line
    stroke.photo = PhotoLink(version: 2, role: .traced)
    let bytes = try JSONEncoder().encode([stroke])
    #expect(PhotoLink.read(bytes) == nil)
    #expect(try JSONDecoder().decode([PathData].self, from: bytes).first?.points == line.points)
  }
}
