import CoreImage
import Testing
import UIKit
@testable import Joodle

@MainActor
struct TutorialTests {
  @Test func coachmarksStayInsideTheSafeAreaAndClearTheTarget() {
    for bounds in [
      CGRect(x: 0, y: 32, width: 1133, height: 691),
      CGRect(x: 0, y: 32, width: 744, height: 1080),
      CGRect(x: 20, y: 59, width: 320, height: 460)
    ] {
      for target in [
        CGRect(x: bounds.maxX - 60, y: bounds.minY + 12, width: 44, height: 44),
        CGRect(x: bounds.minX + 8, y: bounds.maxY - 52, width: 44, height: 44),
        CGRect(x: bounds.midX - 30, y: bounds.midY, width: 60, height: 4)
      ] {
        for position in [TooltipPosition.above, .below, .leading, .trailing, .auto] {
          for height: CGFloat in [46, 1200] {
            let frame = TutorialTooltipView.placement(
              in: bounds, target: target, position: position, size: CGSize(width: 332, height: height))
            #expect(bounds.contains(frame))
            #expect(frame.height >= 44)
            #expect(!frame.intersects(target))
          }
        }
      }
    }
  }

  #if targetEnvironment(simulator)
  @Test func shutterOrientsTheFrameOnce() async throws {
    let camera = CameraReferenceContext()
    let ci = CIContext()
    let space = CGColorSpaceCreateDeviceRGB()
    let square = CGRect(x: 0, y: 0, width: 80, height: 80)
    let marker = CIImage(color: .red).cropped(to: CGRect(x: 0, y: 0, width: 40, height: 40))
    let stripe = CIImage(color: .green).cropped(to: CGRect(x: 0, y: 40, width: 80, height: 40))
    let upright = marker.composited(over: stripe).composited(over: CIImage(color: .blue)).cropped(to: square)

    func pixels(_ image: CIImage) -> [UInt8] {
      var bytes = [UInt8](repeating: 0, count: 80 * 80 * 4)
      ci.render(image, toBitmap: &bytes, rowBytes: 320, bounds: square, format: .RGBA8, colorSpace: space)
      return bytes
    }

    let cases: [(UIInterfaceOrientation?, CGImagePropertyOrientation, CGFloat)] = [
      (nil, .left, 0), (.portrait, .left, 0), (.portraitUpsideDown, .right, 0),
      (.landscapeLeft, .down, 0), (.landscapeRight, .up, 0), (.portrait, .up, 90),
      (.landscapeLeft, .right, 270)
    ]
    for (interface, input, rotation) in cases {
      var buffer: CVPixelBuffer?
      CVPixelBufferCreate(nil, 80, 80, kCVPixelFormatType_32BGRA, nil, &buffer)
      let frame = try #require(buffer)
      ci.render(upright.oriented(input), to: frame, bounds: square, colorSpace: space)
      camera.controller.storeFrame(frame, device: nil, rotation: rotation)
      camera.captureOrientation = { interface }
      camera.mode = .live
      await camera.capture()
      let photo = try #require(camera.backdropImage)
      let result = try #require(photo.cgImage)
      #expect(photo.imageOrientation == .up)
      #expect(camera.backdropRotation == .zero)
      let matches = pixels(CIImage(cgImage: result)) == pixels(upright)
      #expect(matches, "Interface \(String(describing: interface)), buffer rotation \(rotation)")
    }
  }
  #endif
}
