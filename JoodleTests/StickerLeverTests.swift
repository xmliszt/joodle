import SwiftUI
import Testing
@testable import Joodle

@MainActor
struct StickerLeverTests {
  @Test(arguments: [false, true], [false, true])
  func leverKeepsItsSeatUntilTheNewFinishResolves(previous: Bool, next: Bool) {
    func result(_ finish: StickerFinish, _ eligible: Bool) -> StickerAnimationPreview.Eligibility {
      eligible ? .success(StickerAnimation(finish: finish, strokeCount: 2, frameCount: 12, png: Data())) : .failure(.tooComplex)
    }
    var preview = StickerAnimationPreview()
    let first = preview.id
    preview.complete(result(.original, previous), for: first)
    preview.enabled = previous
    preview.select(.outline)
    preview.complete(result(.original, !previous), for: first)
    #expect(preview.showsLever == previous)
    #expect(preview.enabled == previous)
    #expect(preview.selected == nil)
    #expect(preview.addHint == "Adds a still sticker")
    #expect(!preview.shouldAutoplay(visible: true, reduceMotion: false, scenePhase: .active))
    preview.complete(result(.outline, next), for: preview.id)
    #expect(preview.showsLever == next)
    #expect(preview.ready == (previous && next))
    #expect(!preview.shouldAutoplay(visible: true, reduceMotion: true, scenePhase: .active))
    preview.select(.original)
    #expect(preview.showsLever == previous)
    preview.select(.outline)
    #expect(preview.showsLever == next)
  }

  @Test func lampHoldsSteadyWithReducedMotionAndCancelsWarmUp() async {
    let lamp = StickerLamp()
    await lamp.illuminate(powered: true, reduceMotion: true)
    #expect(lamp.power == 0.6 && lamp.phase == 0)
    await lamp.illuminate(powered: true, visible: false, reduceMotion: false)
    #expect(lamp.power == 0)
    let task = Task { await lamp.illuminate(powered: true, reduceMotion: false) }
    await Task.yield()
    task.cancel()
    await lamp.illuminate(powered: false, reduceMotion: false)
    await task.value
    #expect(lamp.power == 0)
  }

  @Test func ignitionHasTwoDipsBeforeTheThreeSecondChase() {
    var lights = StickerMarquee()
    var peaks = 0
    var rising = false
    for sample in 1...500 {
      let previous = lights.power
      lights.advance(by: 0.001)
      if rising && lights.power < previous { peaks += 1 }
      rising = lights.power > previous
      #expect(lights.power >= 0 && lights.power <= 1)
      if sample < 500 { #expect(lights.phase == 0) }
    }
    #expect(peaks == 2 && lights.power == 1)
    lights.advance(by: 1.5)
    #expect(abs(lights.phase - 0.5) < 0.0001)
    lights.advance(by: 1.4999)
    #expect(lights.phase > 0.9999)
    lights.advance(by: 0.0002)
    #expect(lights.phase < 0.0001)
    lights.advance(by: 1.5)
    let paused = lights.phase
    lights.pause(powered: true)
    #expect(lights.phase == paused && lights.power == 1)
  }

  @Test func onlyTheOffStopResetsIgnition() {
    var travel = StickerLeverTravel()
    var lights = StickerMarquee()
    lights.advance(by: 1.25)
    #expect(lights.phase == 0.25)
    let partial = travel.track(0.45)
    #expect(partial == nil)
    lights.advance(by: 0.75)
    #expect(lights.phase == 0.5 && lights.power == 1)
    let returned = travel.select(true, powered: true, reduceMotion: true)
    #expect(returned == true)
    lights.pause(powered: returned == true)
    lights.advance(by: 0.75)
    #expect(lights.phase == 0.75 && lights.power == 1)
    let off = travel.track(0)
    #expect(off == false)
    lights.pause(powered: off == true)
    #expect(lights.phase == 0 && lights.power == 0)
    lights.advance(by: 0.07)
    #expect(lights.phase == 0 && lights.power == 0.82)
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
  func retapAndDragInvalidatePendingSnaps(powered: Bool) throws {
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
    let reduced = travel.select(!powered, powered: powered, reduceMotion: true)
    #expect(reduced == !powered)
    #expect(travel.snap == nil)
  }

  @Test func renderedGripStaysCenteredOnBothStopsAndAtMidpoint() async throws {
    let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
    let window = UIWindow(windowScene: scene)
    let latches = HStack(spacing: 0) {
      ForEach(0..<3) { step in
        StickerArm(size: CGSize(width: 60, height: 192), progress: CGFloat(step) / 2, range: 132, lamp: StickerLamp())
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
    for (step, y) in [30, 96, 162].enumerated() {
      let row = y * 3
      let center = (step * 60 + 30) * 3
      let redGrip = (center - 88...center + 88).filter { x in
        let index = (row * raster.width + x) * 4
        return Int(pixels[index]) - Int(pixels[index + 1]) > 55
      }
      let left = try #require(redGrip.first)
      let right = try #require(redGrip.last)
      #expect(abs(left + right + 1 - 2 * center) < 6)
      #expect((step == 1 ? 132...150 : 100...120).contains(right - left))
    }
  }
}
