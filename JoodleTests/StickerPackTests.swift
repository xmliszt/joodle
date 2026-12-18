import SwiftUI
import Testing
@testable import Joodle

@MainActor
struct StickerPackTests {
  @Test func dragAndReleaseKeepTheIncomingFinishMovingInTheSameDirection() {
    for direction in [-1, 1] {
      var track = StickerCarousel()
      let incoming = direction == 1 ? 1 : 4
      let sign = CGFloat(direction)
      for translation in [12.0, 45, 112] {
        track.track(translation: -sign * translation, stride: 180)
        let offset = StickerCarousel.distance(incoming, from: track.position)
        #expect(abs(offset * 180 - sign * (180 - translation)) < 0.001)
        #expect(track.target == 0)
      }
      let origin = track.position
      track.select(track.destination(velocity: 0, stride: 180), reduceMotion: false)
      #expect(track.position == origin)
      #expect(track.finish(at: track.target) == (direction == 1 ? .outline : .shiny))
      for sample in 1...20 {
        let previous = track.position
        track.settle(from: origin, fraction: CGFloat(sample) / 20)
        #expect(sign * (track.position - previous) >= 0)
        #expect(sign * track.position <= 1)
      }
      #expect(StickerCarousel.distance(incoming, from: track.position) == 0)
    }
  }

  @Test func repeatedSwipesCanCatchTheCurrentPositionAndWrap() {
    var track = StickerCarousel()
    track.select(4, reduceMotion: true)
    track.track(translation: -14, stride: 200)
    #expect(track.destination(velocity: -550, stride: 200) == 5)
    let start = track.position
    track.select(5, reduceMotion: false)
    track.settle(from: start, fraction: 0.25)
    let caught = track.position
    track.track(translation: 40, stride: 200)
    #expect(track.position == caught - 0.2)
    track.select(5, reduceMotion: true)
    #expect(track.finish(at: track.target) == .original)
    #expect(track.position == 5)
  }

  @Test func inversionMovesToOppositeWallWithoutReturningToAnAnchor() {
    var pile = StickerSimulation()
    pile.resize(count: 1)
    let down = StickerTilt(x: 0, y: -1, z: 0).gravity(in: .portrait)
    let up = StickerTilt(x: 0, y: 1, z: 0).gravity(in: .portrait)
    func impacts(_ gravity: CGPoint, frames: Int) -> Int {
      var count = 0
      for _ in 0..<frames {
        if pile.advance(gravity: gravity, elapsed: 1 / 60) { count += 1 }
      }
      return count
    }
    #expect(impacts(down, frames: 120) == 0)
    #expect(pile.bodies[0].center.y == StickerSimulation.vertical.upperBound)
    #expect(impacts(up, frames: 120) == 1)
    #expect(pile.bodies[0].center.y == StickerSimulation.vertical.lowerBound)
    #expect(impacts(up, frames: 240) == 0)
    #expect(pile.bodies[0].velocity == .zero)
    #expect(impacts(CGPoint(x: 1, y: 0), frames: 120) == 1)
    #expect(impacts(down, frames: 120) == 1)
    #expect(pile.bodies[0].center.x == StickerSimulation.horizontal.upperBound)
    let stopped = pile.bodies
    pile.resize(count: 1)
    #expect(impacts(.zero, frames: 120) == 0)
    #expect(pile.bodies == stopped)
  }

  @Test func simultaneousImpactsCoalesceAndElapsedTimeIsBounded() {
    var pile = StickerSimulation()
    pile.resize(count: 2)
    let up = CGPoint(x: 0, y: -1)
    let original = pile.bodies
    let impact = pile.advance(gravity: up, elapsed: 60)
    #expect(!impact)
    #expect(original[0].center.y - pile.bodies[0].center.y < 0.01)
    var impacts = 0
    for _ in 0..<120 {
      if pile.advance(gravity: up, elapsed: 1 / 60) { impacts += 1 }
    }
    #expect(impacts == 1)
    pile.resize(count: 6)
    for frame in 0..<360 {
      let angle = Double(frame) / 40
      _ = pile.advance(gravity: CGPoint(x: cos(angle), y: sin(angle)), elapsed: 1 / 60)
      #expect(pile.bodies.allSatisfy {
        StickerSimulation.horizontal.contains($0.center.x) && StickerSimulation.vertical.contains($0.center.y)
          && abs($0.angle) <= 15 && $0.angularVelocity.isFinite
      })
    }
  }

  @Test func paperTurnsIndependentlyAndCoastsAfterImpact() {
    var pile = StickerSimulation()
    pile.resize(count: 2)
    let down = CGPoint(x: 0, y: 1)
    let up = CGPoint(x: 0, y: -1)
    for _ in 0..<120 { _ = pile.advance(gravity: down, elapsed: 1 / 60) }
    let start = pile.bodies
    for _ in 0..<24 { _ = pile.advance(gravity: up, elapsed: 1 / 60) }
    let falling = pile.bodies
    #expect(falling[0].center.y < falling[1].center.y)
    #expect(falling[0].angle > start[0].angle + 3)
    #expect(falling[1].angle < start[1].angle - 3)
    #expect(falling[0].angularVelocity > 0 && falling[1].angularVelocity < 0)
    for _ in 0..<12 { _ = pile.advance(gravity: up, elapsed: 1 / 60) }
    let contact = pile.bodies
    #expect(contact[0].angularVelocity < 0 && contact[1].angularVelocity > 0)
    for _ in 0..<90 { _ = pile.advance(gravity: up, elapsed: 1 / 60) }
    #expect(pile.isResting(gravity: up))
    #expect(pile.bodies[0].angle != contact[0].angle)
    #expect(pile.bodies.allSatisfy { $0.angularVelocity == 0 && $0.center.y == StickerSimulation.vertical.lowerBound })
  }

  @Test func fullPileSettlesAfterGlancingContactsAndWakesForNewGravity() {
    var pile = StickerSimulation()
    pile.resize(count: 6)
    let down = CGPoint(x: 0, y: 1)
    var sideways = false
    for _ in 0..<180 {
      _ = pile.advance(gravity: down, elapsed: 1 / 60)
      if pile.bodies.contains(where: { abs($0.velocity.x) > 0.05 }) { sideways = true }
    }
    #expect(sideways)
    #expect(pile.isResting(gravity: down))
    let stopped = pile.bodies
    var impacts = 0
    for _ in 0..<240 {
      if pile.advance(gravity: CGPoint(x: 0.005, y: 1), elapsed: 1 / 60) { impacts += 1 }
    }
    #expect(impacts == 0)
    #expect(pile.bodies == stopped)
    for gravity in [CGPoint(x: 0, y: -1), CGPoint(x: 1, y: 0), CGPoint(x: -1, y: 0)] {
      #expect(!pile.isResting(gravity: gravity))
      for _ in 0..<300 { _ = pile.advance(gravity: gravity, elapsed: 1 / 60) }
      #expect(pile.isResting(gravity: gravity))
      #expect(pile.bodies.allSatisfy { $0.velocity == .zero && $0.angularVelocity == 0 })
    }
    #expect(pile.bodies.contains { $0.center.x == StickerSimulation.horizontal.lowerBound })
    #expect(pile.bodies != stopped)
  }

  @Test func handleProjectsTowardViewerAtMidpoint() {
    let left = StickerHandle(progress: 0, width: 180)
    let middle = StickerHandle(progress: 0.5, width: 180)
    let right = StickerHandle(progress: 1, width: 180)
    #expect(left.tip.x < 0 && right.tip.x == -left.tip.x)
    #expect(left.tip.y == 0 && abs(right.tip.y) < 0.001)
    #expect(abs(middle.tip.x) < 0.001 && middle.tip.y < 0)
    #expect(middle.diameter > left.diameter && middle.diameter > right.diameter)
  }

  @Test func rainbowDoneUsesWhiteOnOrangeInLightMode() {
    var environment = EnvironmentValues()
    environment.colorScheme = .light
    let fill = StickerPreview.buttonFill(for: .rainbow, scheme: .light).resolve(in: environment)
    #expect(StickerPreview.foreground(for: fill) == .white)
    let luminance = 0.2126 * fill.linearRed + 0.7152 * fill.linearGreen + 0.0722 * fill.linearBlue
    #expect(1.05 / (0.05 + luminance) >= 4.5)
  }
}
