import ImageIO
import Testing
import UIKit

@testable import Joodle

struct ReferencePhotoImporterTests {
  @Test(arguments: [
    (3000, 2250, true, 2048),
    (1280, 1920, true, 1280),
    (3000, 2250, false, 768),
    (8192, 1024, true, 512),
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

  @Test func importsAPictureWithoutReadableDimensionsAtTheTracingSize() async throws {
    let page = CGRect(x: 0, y: 0, width: 4096, height: 2048)
    let data = UIGraphicsPDFRenderer(bounds: page).pdfData {
      $0.beginPage()
      $0.fill(page)
    }
    let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
    let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
    try #require(info?[kCGImagePropertyPixelWidth] == nil)
    let image = try #require(await ReferencePhotoImporter.squareReference(from: data, keepPhotos: true)?.cgImage)
    #expect(image.width == ReferencePhotoImporter.maxPixelDimension / 2)
    #expect(image.height == image.width)
  }

  @MainActor
  @Test func keepsTransparentAreasWhiteAfterEncodingAndReopening() async throws {
    let data = UIGraphicsImageRenderer(size: CGSize(width: 32, height: 32)).pngData { _ in }
    let photo = await ReferencePhotoImporter.squareReference(from: data, keepPhotos: true)
    let jpeg = try DoodlePhotoJPEG(square: #require(photo?.cgImage))
    let image = try #require(UIImage(data: jpeg.data)?.cgImage)
    let context = try #require(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 1,
                                         space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
    context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
    #expect(try #require(context.data?.load(as: UInt8.self)) >= 250)
  }

  @MainActor
  @Test func closingRejectsBothShutterAndPickerWhileThePreviewIsStillLive() async {
    let camera = CameraReferenceContext()
    camera.mode = .live
    camera.cancelLive()
    let flash = camera.captureFlashID
    await camera.capture()
    await camera.importReference {
      Issue.record("Started a picker read during exit")
      return nil
    }
    #expect(camera.captureFlashID == flash && camera.backdropImage == nil)
    camera.reset()
  }

  @MainActor
  @Test func closingAndReopeningTheCameraInvalidatesTheFirstImport() async {
    let camera = CameraReferenceContext()
    camera.mode = .live
    await camera.importReference {
      camera.reset()
      camera.mode = .live
      camera.isCapturing = true
      return UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).jpegData(withCompressionQuality: 1) {
        $0.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
      }
    }
    #expect(camera.isCapturing)
    #expect(camera.backdropImage == nil)
    camera.reset()
  }
}
