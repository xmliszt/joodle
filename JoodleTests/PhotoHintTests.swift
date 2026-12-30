import Foundation
import Testing

@testable import Joodle

struct PhotoHintTests {
  @Test func showsOneArrowAndThreeLightsAcrossFourDrawings() {
    var count = 0
    let now = Date()
    for visit in 1...4 {
      var hint = PhotoHint()
      hint.begin(count: &count, now: now)
      hint.begin(count: &count, now: now)
      #expect(count == min(visit, 3))
      #expect(hint.arrow == (visit == 1))
      #expect(hint.light == (visit <= 3))
    }
  }

  @Test func pausesForThreeSecondsAfterDrawingAndStopsAfterTouchingTheStrip() {
    var count = 0
    let now = Date()
    var hint = PhotoHint()
    hint.begin(count: &count, now: now)
    #expect(hint.ready == now.addingTimeInterval(1))
    hint.pause(now: now)
    #expect(hint.ready == now.addingTimeInterval(3))
    #expect(hint.arrow && hint.light)
    hint.pause(now: now, touched: true)
    hint.pause(now: now)
    #expect(!hint.arrow && !hint.light)
  }
}
