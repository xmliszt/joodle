import SwiftUI
import Testing
@testable import Joodle

@MainActor
struct StickerLeverTests {
  @Test func filmMovesAtThreeAndAHalfTimesTheOriginalRate() {
    var film = StickerFilmstrip()
    film.advance(elapsed: 0.033)
    #expect(abs(film.offset - 0.168) < 0.000001)
    film.advance(elapsed: 0.165)
    #expect(abs(film.offset - 0.008) < 0.000001)
  }

  @Test func missedTicksUseElapsedTimeAtFullSpeed() {
    var film = StickerFilmstrip()
    for elapsed in [0.022, 0.046, 0.13] {
      film.advance(elapsed: elapsed)
    }
    #expect(abs(film.offset - 0.008) < 0.000001)
  }

  @Test(arguments: [false, true])
  func onlyASeatedHandleChangesPower(powered: Bool) throws {
    var travel = StickerLeverTravel()
    let nearStop: CGFloat = powered ? 0.001 : 0.999
    for position in [0.5, 0.5, nearStop, 0.5, nearStop] {
      let change = travel.track(position)
      #expect(change == nil)
      #expect(travel.position == position)
    }
    let release = travel.select(!powered, powered: powered, reduceMotion: false)
    #expect(release == nil)
    let snap = try #require(travel.snap)
    for fraction in [0.2, 0.5, 0.99, 0.9999] {
      let change = travel.advance(snap, fraction: fraction)
      #expect(change == nil)
      let position = try #require(travel.position)
      #expect(position > 0 && position < 1)
    }
    let seated = travel.advance(snap, fraction: 1)
    #expect(seated == !powered)
    #expect(travel.snap == nil)
    let reverse = travel.track(powered ? 1.1 : -0.1)
    #expect(reverse == powered)
  }

  @Test(arguments: [false, true])
  func retapDragAndDeactivationInvalidatePendingSnaps(powered: Bool) throws {
    var travel = StickerLeverTravel()
    _ = travel.select(!powered, powered: powered, reduceMotion: false)
    let first = try #require(travel.snap)
    _ = travel.advance(first, fraction: 0.4)
    let intermediate = travel.position
    _ = travel.select(powered, powered: powered, reduceMotion: false)
    let returning = try #require(travel.snap)
    #expect(returning.start == intermediate)
    let stale = travel.advance(first, fraction: 1)
    #expect(stale == nil)
    _ = travel.track(0.45)
    let interrupted = travel.advance(returning, fraction: 1)
    #expect(interrupted == nil)
    #expect(travel.position == 0.45)
    _ = travel.select(!powered, powered: powered, reduceMotion: false)
    let repeated = try #require(travel.snap)
    travel = StickerLeverTravel()
    let dismissed = travel.advance(repeated, fraction: 1)
    #expect(dismissed == nil)
    let reduced = travel.select(!powered, powered: powered, reduceMotion: true)
    #expect(reduced == !powered)
    #expect(travel.snap == nil)
  }

  @Test func renderedGripStaysCenteredOnBothStopsAndAtMidpoint() async throws {
    let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
    let window = UIWindow(windowScene: scene)
    let latches = VStack(spacing: 0) {
      ForEach(0..<3) { step in
        StickerLatch(width: 180, image: UIImage(), progress: CGFloat(step) / 2, powered: step == 2, light: .zero, moving: false)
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
