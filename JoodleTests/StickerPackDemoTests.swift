import SwiftUI
import Testing
@testable import Joodle

@MainActor
struct StickerPackDemoTests {
  @Test func stickerLimitOpensTheLastPage() {
    typealias Feature = ProFeatureCarousel.Feature
    #expect(Feature.matching(source: "sticker_limit") == .stickers)
    #expect(Feature.matching(source: "experimental_time_backdrop_toggle") == .backdrop)
    #expect(Feature.matching(source: "unknown") == .unlimited)
    #expect(Feature.allCases == [.unlimited, .autotrace, .rainbow, .wiggly, .watermark, .backdrop, .stickers])
    #expect(Feature.stickers.next == .unlimited)
  }

  private func height(_ pouch: StickerContents) -> CGFloat {
    let bodies = pouch.simulation.bodies
    let top = bodies.map { $0.center.y + $0.bounds.low.y }.min() ?? 0
    let bottom = bodies.map { $0.center.y + $0.bounds.high.y }.max() ?? 0
    return bottom - top
  }

  private func advance(_ samples: StickerPackSamples, frames: Int, gravity: CGPoint) {
    for _ in 0..<frames { samples.advance(gravity: gravity, elapsed: 1.0 / 60) }
  }

  @Test func firstFrameHasBothPouchesBeforeActivation() {
    let samples = StickerPackSamples()
    #expect(samples.isComplete)
    #expect(samples.free.simulation.bodies.count == 6)
    #expect(samples.pro.simulation.bodies.count == 20)
    for pouch in [samples.free, samples.pro] {
      let initial = pouch.simulation.bodies
      #expect(initial.map(\.id) == pouch.posters.map(\.id))
      #expect(Set(initial.map(\.id)).count == initial.count)
      #expect(initial.allSatisfy { $0.center.y < 0.4 })
      #expect(Set(initial.map(\.velocity.y)).count > 2)
    }
  }

  @Test func flatStartAndUprightSettleKeepProFull() {
    for gravity in [CGPoint.zero, CGPoint(x: 0, y: 1)] {
      let samples = StickerPackSamples()
      let initial = samples.pro.simulation.bodies
      advance(samples, frames: 42, gravity: gravity)
      #expect(samples.free.simulation.bodies.allSatisfy { $0.center.y > 0.6 })
      #expect(samples.pro.simulation.bodies.map(\.angle) != initial.map(\.angle))
      advance(samples, frames: 160, gravity: gravity)
      #expect(samples.free.simulation.isResting(gravity: gravity))
      #expect(samples.pro.simulation.isResting(gravity: gravity))
      #expect(height(samples.pro) > 0.69)
      #expect(height(samples.pro) > height(samples.free) + 0.23)
    }
  }

  private func meanX(_ pouch: StickerContents) -> CGFloat {
    let bodies = pouch.simulation.bodies
    return bodies.map(\.center.x).reduce(0, +) / CGFloat(bodies.count)
  }

  @Test func landscapeTiltDriftsAfterTheFallAndPreservesLayers() {
    let flat = StickerPackSamples()
    advance(flat, frames: 42, gravity: .zero)
    for orientation in [UIInterfaceOrientation.landscapeLeft, .landscapeRight] {
      let samples = StickerPackSamples()
      let tilt = StickerTilt(x: 0.65, y: -0.7, z: -0.25).gravity(in: orientation)
      advance(samples, frames: 42, gravity: tilt)
      let pouches = [samples.free, samples.pro]
      let start = pouches.map(meanX)
      #expect(start == [meanX(flat.free), meanX(flat.pro)])
      let upright = samples.pro.simulation.bodies
      #expect(upright.contains { $0.center.y > 0.8 })
      advance(samples, frames: 3, gravity: tilt)
      for (before, after) in zip(upright, samples.pro.simulation.bodies) {
        #expect(hypot(before.center.x - after.center.x, before.center.y - after.center.y) < 0.05)
      }
      advance(samples, frames: 150, gravity: tilt)
      #expect(height(samples.pro) > height(samples.free) + 0.22)
      let tilted = pouches.map(meanX)
      let direction: CGFloat = tilt.x > 0 ? 1 : -1
      for (before, after) in zip(start, tilted) {
        #expect((after - before) * direction > 0.08)
      }
      let reversed = CGPoint(x: -tilt.x, y: -tilt.y)
      advance(samples, frames: 160, gravity: reversed)
      #expect(height(samples.pro) > height(samples.free) + 0.22)
      for (before, after) in zip(tilted, pouches.map(meanX)) {
        #expect((before - after) * direction > 0.16)
      }
      #expect(samples.pro.simulation.isResting(gravity: reversed))
    }
  }

  @Test func reentryKeepsTheInterruptedOrSettledPile() {
    let samples = StickerPackSamples()
    for frames in [15, 210] {
      advance(samples, frames: frames, gravity: .zero)
      let free = samples.free.simulation.bodies
      let pro = samples.pro.simulation.bodies
      let away = StickerPackDemo(samples: samples, active: false)
      #expect(!away.moving)
      let returned = StickerPackDemo(samples: samples, active: true)
      #expect(returned.moving)
      #expect(returned.samples.free.simulation.bodies == free)
      #expect(returned.samples.pro.simulation.bodies == pro)
      if frames == 210 {
        #expect(free.allSatisfy { $0.center.y > 0.6 })
        advance(samples, frames: 1, gravity: .zero)
        #expect(samples.free.simulation.bodies == free)
        #expect(samples.pro.simulation.bodies == pro)
      }
    }
  }

  @Test func onlyAnExposedReducedPreviewConsumesTheFirstDrop() {
    typealias Feature = ProFeatureCarousel.Feature
    for page in Feature.allCases where page != .stickers {
      #expect(!page.showsStillStickers(reduceMotion: true, partiallyVisible: false))
    }
    #expect(!Feature.backdrop.showsStillStickers(reduceMotion: false, partiallyVisible: true))
    #expect(!Feature.stickers.showsStillStickers(reduceMotion: false, partiallyVisible: false))
    #expect(Feature.backdrop.showsStillStickers(reduceMotion: true, partiallyVisible: true))
    #expect(Feature.stickers.showsStillStickers(reduceMotion: true, partiallyVisible: false))
  }

  @Test func reducedComparisonStartsSettledBeforeSelection() {
    let samples = StickerPackSamples.still
    #expect(samples.isComplete)
    #expect(height(samples.pro) > height(samples.free) + 0.22)
    for pouch in [samples.free, samples.pro] {
      #expect(pouch.simulation.bodies.allSatisfy {
        abs($0.center.y - $0.limits.maxY) <= CGFloat.ulpOfOne && $0.velocity == .zero && $0.angularVelocity == 0
      })
    }
    let resumed = StickerPackSamples(settled: true)
    #expect(resumed.free.simulation.bodies == samples.free.simulation.bodies)
    #expect(resumed.pro.simulation.bodies == samples.pro.simulation.bodies)
    advance(resumed, frames: 60, gravity: CGPoint(x: 0.8, y: 0))
    #expect(meanX(resumed.pro) > meanX(samples.pro) + 0.08)
  }

  @Test func missingOrIncompleteAtlasDisablesMotion() throws {
    let atlas = try #require(UIImage(named: "StickerPackSamples")?.cgImage)
    let pieces = StickerPackSamples.pieces(from: atlas)
    #expect(pieces.count == 20)
    let cropped = atlas.cropping(to: CGRect(x: 0, y: 0, width: atlas.width, height: atlas.height - 1))
    let blankTile = UIGraphicsImageRenderer(size: CGSize(width: 50, height: 40)).image { context in
      context.fill(CGRect(x: 0, y: 0, width: 50, height: 40))
      context.cgContext.clear(CGRect(x: 40, y: 30, width: 10, height: 10))
    }
    for image in [nil, cropped, blankTile.cgImage] {
      #expect(StickerPackSamples.pieces(from: image).isEmpty)
    }
    for partial in [[], Array(pieces.dropLast())] {
      let samples = StickerPackSamples(pieces: partial)
      #expect(!samples.isComplete)
      #expect(!StickerPackDemo(samples: samples, active: true).moving)
      advance(samples, frames: 1, gravity: .zero)
      #expect(samples.free.simulation.bodies.isEmpty)
      #expect(samples.pro.simulation.bodies.isEmpty)
    }
  }
}
