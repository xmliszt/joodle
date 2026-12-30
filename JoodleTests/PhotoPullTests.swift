import Foundation
import Testing

@testable import Joodle

struct PhotoPullTests {
  @Test func selectsTheNearestStopIncludingTheTwoTies() {
    let pull = PhotoPull(pitch: 84)
    #expect([-4, 41.9, 42, 125.9, 126, 180].map(pull.nearest) ==
      [.paper, .paper, .tracing, .tracing, .kept, .kept])
  }

  @Test func projectsRecentFingerVelocityFor150Milliseconds() {
    func release(_ travel: CGFloat, at time: Double) -> PhotoStop {
      var pull = PhotoPull(pitch: 84)
      pull.press(0, rim: 0, time: 0)
      pull.move(travel, rim: 0, time: 0.05)
      pull.release(travel, rim: 0, time: time, reduced: false)
      return pull.stop
    }
    #expect(release(10, at: 0.05) == .tracing)
    #expect(release(11, at: 0.05) == .kept)
    #expect(release(-11, at: 0.05) == .paper)
    #expect(release(-11, at: 0.16) == .tracing)
  }

  @Test func movingGlassKeepsTheTabNearTheFingerWithoutAddingReleaseSpeed() {
    var pull = PhotoPull(pitch: 84)
    pull.press(550, rim: 493, time: 0)
    let travel = pull.travel(rim: 550, time: 0.05)
    #expect(abs(550 + travel - 493 - 84) < 4.1)
    #expect(pull.saveStop(rim: 550, time: 0.05) == .paper)
    pull.release(550, rim: 550, time: 0.05, reduced: false)
    #expect(pull.stop == .paper)
    #expect(pull.flight?.speed == 0)
  }

  @Test func tapWrapsButARegrabStartsAtTheVisiblePoint() {
    var pull = PhotoPull(pitch: 84, stop: .kept)
    pull.press(0, rim: 0, time: 0)
    pull.release(2, rim: 0, time: 0.01, reduced: false)
    #expect(pull.stop == .paper)
    #expect(pull.saveStop(rim: 0, time: 0.02) == .paper)
    let before = pull.travel(rim: 0, time: 0.09)
    #expect(before > 0 && before < 168)
    pull.press(100, rim: 0, time: 0.09)
    #expect(pull.travel(rim: 0, time: 0.09) == before)
    pull.release(100, rim: 0, time: 0.25, reduced: true)
    #expect(pull.stop == pull.nearest(before))
    pull.finish(at: 0.41)
    #expect(!pull.moving)
  }

  @Test func overpullStaysWithinTheAvailableClearance() {
    var pull = PhotoPull(pitch: 84)
    pull.press(0, rim: 0, time: 0)
    pull.move(-500, rim: 0, time: 0.5)
    #expect(pull.travel(rim: 0, time: 0.5) == -4)
    pull.move(600, rim: 0, time: 1)
    #expect(pull.travel(rim: 0, time: 1) == 180)
    pull.outward = 0
    #expect(pull.travel(rim: 0, time: 1) == 168)
  }
}
