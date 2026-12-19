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
      samples.prepare(reduceMotion: false)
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

  @Test func landscapeTiltDriftsAfterTheFallAndPreservesLayers() {
    for orientation in [UIInterfaceOrientation.landscapeLeft, .landscapeRight] {
      let samples = StickerPackSamples()
      samples.prepare(reduceMotion: false)
      let tilt = StickerTilt(x: 0.65, y: -0.7, z: -0.25).gravity(in: orientation)
      advance(samples, frames: 42, gravity: tilt)
      let upright = samples.pro.simulation.bodies
      #expect(upright.contains { $0.center.y > 0.8 })
      advance(samples, frames: 3, gravity: tilt)
      for (before, after) in zip(upright, samples.pro.simulation.bodies) {
        #expect(hypot(before.center.x - after.center.x, before.center.y - after.center.y) < 0.05)
      }
      advance(samples, frames: 150, gravity: tilt)
      #expect(height(samples.pro) > height(samples.free) + 0.22)
      for (before, after) in zip(upright, samples.pro.simulation.bodies) {
        #expect((after.center.x - before.center.x) * tilt.x >= -0.01)
      }
      let reversed = CGPoint(x: -tilt.x, y: -tilt.y)
      advance(samples, frames: 160, gravity: reversed)
      #expect(height(samples.pro) > height(samples.free) + 0.22)
      #expect(samples.pro.simulation.isResting(gravity: reversed))
    }
  }

  @Test func interruptionPreservesPositionsAndNewVisitReplays() {
    let samples = StickerPackSamples()
    let start = ContinuousClock.now
    samples.prepare(reduceMotion: false, now: start)
    let initial = samples.pro.simulation.bodies
    advance(samples, frames: 15, gravity: .zero)
    let interrupted = samples.pro.simulation.bodies
    samples.prepare(reduceMotion: false, now: start + .seconds(3))
    #expect(samples.pro.simulation.bodies == interrupted)
    samples.needsEntrance = true
    samples.prepare(reduceMotion: false, now: start + .seconds(1))
    #expect(samples.pro.simulation.bodies == interrupted)
    samples.needsEntrance = true
    samples.prepare(reduceMotion: false, now: start + .seconds(3))
    #expect(samples.pro.simulation.bodies == initial)
    samples.prepare(reduceMotion: true)
    #expect(height(samples.pro) > height(samples.free) + 0.22)
    for pouch in [samples.free, samples.pro] {
      #expect(pouch.simulation.bodies.allSatisfy { $0.velocity == .zero && $0.angularVelocity == 0 })
    }
    samples.prepare(reduceMotion: false)
    #expect(samples.pro.simulation.bodies == initial)
  }
}
