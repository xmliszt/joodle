import SwiftUI
import Testing
@testable import Joodle

@MainActor
struct StickerLeverTests {
  @Test func filmMovesAtThreeAndAHalfTimesTheOriginalRate() {
    var film = StickerFilmstrip()
    film.advance(elapsed: 0.033, progress: 1)
    #expect(abs(film.offset - 0.168) < 0.000001)
    film.advance(elapsed: 0.165, progress: 1)
    #expect(abs(film.offset - 0.008) < 0.000001)
  }

  @Test func missedTicksAndPartialTravelUseElapsedTime() {
    var film = StickerFilmstrip()
    for elapsed in [0.022, 0.046, 0.13] {
      film.advance(elapsed: elapsed, progress: 0.5)
    }
    #expect(abs(film.offset - 0.504) < 0.000001)
    film.advance(elapsed: 0.1, progress: 0)
    #expect(film.offset == 0)
  }

  @Test func renderedGripStaysCenteredOnBothStopsAndAtMidpoint() async throws {
    let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
    let window = UIWindow(windowScene: scene)
    let latches = VStack(spacing: 0) {
      ForEach(0..<3) { step in
        StickerLatch(width: 180, image: UIImage(), progress: CGFloat(step) / 2, light: .zero, moving: false)
          .frame(height: 64)
      }
    }
    .background(Color.green)
    let host = UIHostingController(rootView: latches)
    host.safeAreaRegions = []
    window.rootViewController = host
    window.isHidden = false
    defer { window.isHidden = true }
    window.layoutIfNeeded()
    try await Task.sleep(for: .seconds(1))

    let format = UIGraphicsImageRendererFormat()
    format.scale = 3
    let image = UIGraphicsImageRenderer(size: CGSize(width: 180, height: 192), format: format).image { context in
      context.cgContext.translateBy(x: 90 - window.bounds.midX, y: 96 - window.bounds.midY)
      window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
    }
    Attachment.record(try #require(image.pngData()), named: "grips.png")
    let raster = try #require(image.cgImage)
    let bitmap = try #require(CGContext(data: nil, width: raster.width, height: raster.height, bitsPerComponent: 8,
      bytesPerRow: raster.width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    bitmap.draw(raster, in: CGRect(x: 0, y: 0, width: raster.width, height: raster.height))
    let pixels = try #require(bitmap.data?.assumingMemoryBound(to: UInt8.self))
    for (step, x) in [27, 98, 153].enumerated() {
      let row = (step * 64 + 32) * 3
      func pixel(_ y: Int) -> (red: Int, green: Int, blue: Int) {
        let index = (y * raster.width + x * 3) * 4
        return (Int(pixels[index]), Int(pixels[index + 1]), Int(pixels[index + 2]))
      }
      let plate = (row - 96)..<(row + 96)
      func onPlate(_ y: Int) -> Bool {
        let color = pixel(y)
        return color.green - color.red < 20
      }
      let top = try #require(plate.first(where: onPlate))
      let bottom = try #require(plate.last(where: onPlate))
      let center = (top + bottom + 1) / 2
      let above = try #require((20...50).first {
        let color = pixel(center - $0)
        return step == 2 ? color.red - color.blue > 40 : color.red > 85
      })
      let below = try #require((20...50).last {
        let color = pixel(center + $0)
        return color.blue - color.red > 2
      })
      #expect((30...46).contains(above))
      #expect((30...46).contains(below))
      #expect(abs(above - below) <= 6, "Grip at step \(step) extends \(above) pixels up and \(below) down")
    }
  }

  @Test(arguments: [120.0, 144.0, 180.0])
  func gripStaysInsidePlateThroughTravel(width: CGFloat) {
    var previous = -width
    for step in 0...100 {
      let grip = StickerHandle(progress: CGFloat(step) / 100, width: width)
      #expect(grip.tip.x > previous)
      #expect(abs(grip.tip.y) < 0.2)
      #expect(abs(grip.tip.x) + grip.diameter / 2 < width * 0.5)
      #expect(abs(grip.tip.y) + grip.diameter / 2 < width * 0.16)
      previous = grip.tip.x
    }
  }
}
