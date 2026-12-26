import Testing
@testable import Joodle

@MainActor
struct FilmReelTests {
  private func reel(mood: Mood?) -> (reel: FilmReel, settled: () -> [Int]) {
    let reel = FilmReel(mood: mood)
    var settled: [Int] = []
    reel.onSettle = { settled.append($0) }
    return (reel, { settled })
  }

  @Test func passingFramesReportsOnlyTheOneItStopsOn() {
    let (reel, settled) = reel(mood: nil)
    reel.hold()
    reel.pull(by: 3.2)
    #expect(settled().isEmpty)
    reel.release(velocity: 0, reduceMotion: true)
    #expect(settled() == [3])
    #expect(reel.mood == .okay)
  }

  @Test func finishingMidTravelReportsTheFrameItWasHeadingForOnce() {
    let (reel, settled) = reel(mood: .awful)
    reel.wind(to: 5, reduceMotion: false)
    #expect(settled().isEmpty)
    reel.finish()
    reel.finish()
    #expect(settled() == [5])
  }

  @Test func theEndOfADragAfterATapDoesNotReportAgain() {
    let (reel, settled) = reel(mood: .awful)
    reel.hold()
    reel.wind(to: 2, reduceMotion: true)
    reel.release(velocity: 0, reduceMotion: true)
    #expect(settled() == [2])
  }
}
