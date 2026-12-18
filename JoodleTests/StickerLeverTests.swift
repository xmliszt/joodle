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
    let handles = VStack(spacing: 0) {
      ForEach(0..<3) { step in
        StickerHandle(progress: CGFloat(step) / 2, width: 180)
          .frame(width: 180, height: 180 * 0.32)
          .frame(height: 64)
      }
    }
    .background(Color.green)
    let host = UIHostingController(rootView: handles)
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
    for (step, x) in [25, 98, 155].enumerated() {
      let center = (step * 64 + 32) * 3
      func grip(at y: Int) -> Bool {
        let pixel = ((center + y) * raster.width + x * 3) * 4
        let red = Int(pixels[pixel])
        let green = Int(pixels[pixel + 1])
        return step == 1 ? red < 80 : green - red < 20
      }
      let above = (0..<90).prefix { grip(at: -$0) }.count
      let below = (0..<90).prefix { grip(at: $0) }.count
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
