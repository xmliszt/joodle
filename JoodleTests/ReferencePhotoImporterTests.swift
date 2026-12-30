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
