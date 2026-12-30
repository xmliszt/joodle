import Testing
import UIKit

@testable import Joodle

struct ReferencePhotoImporterTests {
  @Test(arguments: [
    (3000, 2250, true, 2048),
    (1280, 1920, true, 1280),
    (3000, 2250, false, 768),
  ])
  func limitsTheSquareOnlyWhenKeepingPhotos(width: Int, height: Int, keep: Bool, side: Int) async throws {
    let size = CGSize(width: width, height: height)
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    let data = UIGraphicsImageRenderer(size: size, format: format).jpegData(withCompressionQuality: 0.9) {
      $0.fill(CGRect(origin: .zero, size: size))
    }
    let result = await ReferencePhotoImporter.squareReference(from: data, keepPhotos: keep)
    let image = try #require(result?.cgImage)
    #expect(image.width == side && image.height == side)
  }
}
