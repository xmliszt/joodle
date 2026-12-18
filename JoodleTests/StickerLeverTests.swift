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
