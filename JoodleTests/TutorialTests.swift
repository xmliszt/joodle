import AVFoundation
import Combine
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

  @Test(arguments: LayoutFixture.all)
  func canvasHintsShowTheirWholeMessage(on fixture: LayoutFixture) {
    let context = fixture.context
    let spec = LayoutSpec.resolve(context)
    let container = spec.canvasContainer(in: context)
    let height = spec.canvasDisplaySide(in: container) + spec.canvasContainerChromeHeight
    let canvas = CGRect(
      x: container.expandedCenterX - container.expandedWidth / 2,
      y: container.expandedCenterY.map { $0 - height / 2 } ?? container.topOffset,
      width: container.expandedWidth, height: height)
    let bounds = CGRect(origin: .zero, size: context.size).inset(by: UIEdgeInsets(
      top: context.safeArea.top, left: context.safeArea.leading,
      bottom: context.safeArea.bottom, right: context.safeArea.trailing))
    let threeLines = CGSize(width: 332, height: 96)
    let hint = TutorialTooltipView.placement(in: bounds, target: canvas, position: .below, size: threeLines)
    #expect(hint.height == threeLines.height)
    #expect(bounds.contains(hint))
  }

  #if targetEnvironment(simulator)
  private let context = CIContext()

  private func markedFrame() throws -> CVPixelBuffer {
    var buffer: CVPixelBuffer?
    CVPixelBufferCreate(nil, 120, 80, kCVPixelFormatType_32BGRA, nil, &buffer)
    let frame = try #require(buffer)
    let image = [CIColor.red, .green, .blue, .yellow].enumerated().reduce(CIImage(color: .black)) { image, pair in
      let x = pair.offset.isMultiple(of: 2) ? 20 : 60
      let y = pair.offset < 2 ? 40 : 0
      let rect = CGRect(x: x, y: y, width: 40, height: 40)
      return CIImage(color: pair.element).cropped(to: rect).composited(over: image)
    }
    context.render(image, to: frame)
    return frame
  }

  private func corners(_ photo: UIImage) throws -> String {
    #expect(photo.imageOrientation == .up)
    let image = CIImage(cgImage: try #require(photo.cgImage))
    #expect(image.extent.width == image.extent.height)
    let side = image.extent.width
    let points = [CGPoint(x: 1, y: 3), CGPoint(x: 3, y: 3), CGPoint(x: 1, y: 1), CGPoint(x: 3, y: 1)]
    return points.map { point in
      var bytes = [UInt8](repeating: 0, count: 4)
      let bounds = CGRect(x: point.x * side / 4, y: point.y * side / 4, width: 1, height: 1)
      context.render(image, toBitmap: &bytes, rowBytes: 4, bounds: bounds, format: .RGBA8,
                     colorSpace: CGColorSpaceCreateDeviceRGB())
      let (red, green, blue) = (bytes[0], bytes[1], bytes[2])
      if red > 150 && green > 150 && blue < 130 { return "Y" }
      if red > max(green, blue) { return "R" }
      if green > max(red, blue) { return "G" }
      return blue > max(red, green) ? "B" : "?"
    }.joined()
  }

  @Test func capturePublishesThePhotoOnceTheCameraIsIdle() async throws {
    let camera = CameraReferenceContext()
    camera.controller.storeFrame(try markedFrame(), device: nil, rotation: 0)
    camera.mode = .live
    var modes = [CameraReferenceMode]()
    let observer = camera.$backdropImage.compactMap { $0 }.sink { _ in modes.append(camera.mode) }
    defer { observer.cancel() }
    var shutters = 0
    await camera.capture { shutters += 1 }
    await camera.capture { shutters += 1 }
    #expect(shutters == 1)
    #expect(modes == [.idle])
  }

  @Test func editorRetainsPortraitConversion() async throws {
    let camera = CameraReferenceContext()
    let frame = try markedFrame()
    camera.controller.storeFrame(frame, device: nil, rotation: 0)
    camera.mode = .live
    await camera.capture()
    let image = try #require(camera.backdropImage)
    #expect(try corners(image) == "BRYG")
  }

  private struct Camera: ReferenceCamera {
    let position: AVCaptureDevice.Position
    let interface: AVCaptureVideoOrientation
    let angle: CGFloat?
    let preview: CGFloat?

    func rotationAngle(for orientation: AVCaptureVideoOrientation) -> CGFloat? {
      #expect(orientation == interface)
      return angle
    }

    func previewAngle(in session: AVCaptureSession) -> CGFloat? {
      #expect(angle == nil)
      return preview
    }
  }

  @Test func sameFrameInEditorAndTutorial() async throws {
    let frame = try markedFrame()
    let input = CIImage(cvPixelBuffer: frame)
    let source = try #require(context.createCGImage(input, from: input.extent))
    Attachment.record(try #require(UIImage(cgImage: source).pngData()), named: "sensor.png")
    for position in [AVCaptureDevice.Position.back, .front] {
      let device = Camera(position: position, interface: .landscapeRight, angle: nil, preview: 0)
      let camera = CameraReferenceContext()
      camera.controller.storeFrame(frame, device: device, rotation: 0)
      let legacy = position == .front ? "RBGY" : "BRYG"
      let sceneAligned = position == .front ? "GRYB" : "RGBY"

      for fixture in [nil, LayoutFixture.iPhone17, .duoInnerLandscape, .iPadMini.landscape] {
        camera.tutorialScene = { fixture.map { ($0.idiom, .landscapeRight) } }
        camera.mode = .live
        await camera.capture()
        let photo = try #require(camera.backdropImage)
        let lens = position == .front ? "front" : "back"
        let route = fixture?.name ?? "editor"
        Attachment.record(try #require(photo.pngData()), named: "\(route)-\(lens).png")
        #expect(camera.backdropRotation == .zero)
        #expect(try corners(photo) == (fixture?.idiom == .pad ? sceneAligned : legacy))
      }
    }
  }

  @Test func captureUsesTheDeliveringCameraAndSubtractsBufferRotationOnce() async throws {
    let frame = try markedFrame()
    let camera = CameraReferenceContext()
    let cases: [(UIInterfaceOrientation, Camera, CGFloat, String)] = [
      (.portrait, Camera(position: .back, interface: .portrait, angle: 0, preview: 90), 0, "RGBY"),
      (.portraitUpsideDown, Camera(position: .front, interface: .portraitUpsideDown, angle: 270, preview: 90), 0, "YGBR"),
      (.landscapeLeft, Camera(position: .back, interface: .landscapeLeft, angle: 180, preview: 0), 0, "YBGR"),
      (.landscapeRight, Camera(position: .front, interface: .landscapeRight, angle: 270, preview: 0), 90, "BYRG"),
      (.landscapeRight, Camera(position: .back, interface: .landscapeRight, angle: 90, preview: 0), 180, "GYRB"),
      (.landscapeLeft, Camera(position: .front, interface: .landscapeLeft, angle: 180, preview: 0), 180, "GRYB"),
      (.portrait, Camera(position: .back, interface: .portrait, angle: nil, preview: 90), 90, "RGBY"),
      (.landscapeLeft, Camera(position: .front, interface: .landscapeLeft, angle: nil, preview: 0), 270, "RBGY"),
      (.landscapeRight, Camera(position: .back, interface: .landscapeRight, angle: nil, preview: 270), 180, "BRYG")
    ]
    for (interface, device, rotation, expected) in cases {
      camera.controller.storeFrame(frame, device: device, rotation: rotation)
      camera.tutorialScene = { (.pad, interface) }
      camera.mode = .live
      await camera.capture()
      let photo = try #require(camera.backdropImage)
      #expect(try corners(photo) == expected)
    }
  }

  @Test func scaledSquareAndAlbumKeepTheFrontCameraMirror() async throws {
    let controller = CameraReferenceController()
    let camera = Camera(position: .front, interface: .landscapeLeft, angle: 270, preview: 0)
    controller.storeFrame(try markedFrame(), device: camera, rotation: 180)
    let rendered = await controller.latestSquareFrame(maxPixelDimension: 64, interfaceOrientation: .landscapeLeft)
    let result = try #require(rendered)
    #expect(result.square.width == 64)
    #expect(try corners(result.backdrop) == "RBGY")
    Attachment.record(try #require(result.backdrop.pngData()), named: "scaled-front.png")
    let data = try #require(CameraReferenceController.makeCapturedPhotoData(from: result.square))
    Attachment.record(data, named: "album-front.jpg")
    let saved = try #require(UIImage(data: data))
    #expect(try corners(saved) == "RBGY")
    let imported = await ReferencePhotoImporter.squareReference(from: data)
    let reference = try #require(imported)
    #expect(try corners(reference) == "RBGY")
  }
  #endif
}
