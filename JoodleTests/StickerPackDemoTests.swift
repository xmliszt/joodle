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

  @Test func bothPouchesDropFromTheSeamAndWakeOnTilt() async throws {
    let samples = StickerPackSamples()
    try await samples.prepare(reduceMotion: false)
    #expect(samples.free.simulation.bodies.count == 6)
    #expect(samples.pro.simulation.bodies.count == 20)
    let down = CGPoint(x: 0, y: 1)
    for pouch in [samples.free, samples.pro] {
      let initial = pouch.simulation.bodies
      #expect(initial.map(\.id) == pouch.posters.map(\.id))
      #expect(Set(initial.map(\.id)).count == initial.count)
      #expect(initial.allSatisfy { $0.center.y < 0.4 })
      #expect(Set(initial.map(\.velocity.y)).count > 2)
      for _ in 0..<180 {
        _ = pouch.simulation.advance(gravity: down, elapsed: 1.0 / 60)
      }
      #expect(pouch.simulation.isResting(gravity: down))
      #expect(pouch.simulation.bodies.allSatisfy { $0.center.y == $0.limits.maxY })
      #expect(pouch.simulation.bodies.map(\.angle) != initial.map(\.angle))
      for _ in 0..<120 {
        _ = pouch.simulation.advance(gravity: CGPoint(x: -0.7, y: -0.7), elapsed: 1.0 / 60)
      }
      #expect(pouch.simulation.bodies.allSatisfy { $0.center.x < 0.25 && $0.center.y < 0.4 })
    }
  }

  @Test func interruptionPreservesPositionsAndReduceMotionReplacesTheDrop() async throws {
    let samples = StickerPackSamples()
    try await samples.prepare(reduceMotion: false)
    _ = samples.pro.simulation.advance(gravity: CGPoint(x: 0, y: 1), elapsed: 0.04)
    let interrupted = samples.pro.simulation.bodies
    try await samples.prepare(reduceMotion: false)
    #expect(samples.pro.simulation.bodies == interrupted)
    samples.needsEntrance = true
    try await samples.prepare(reduceMotion: false)
    #expect(samples.pro.simulation.bodies == interrupted)
    try await samples.prepare(reduceMotion: true)
    for pouch in [samples.free, samples.pro] {
      let bodies = pouch.simulation.bodies
      #expect(bodies.allSatisfy { $0.velocity == .zero && $0.angularVelocity == 0 })
      #expect(bodies.contains { $0.center.y > 0.65 })
    }
  }
}
