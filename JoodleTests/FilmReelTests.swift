import Testing
@testable import Joodle

@MainActor
struct FilmReelTests {
  private func reel(mood: Mood?, saves: Bool = true) -> (reel: FilmReel, saved: () -> [Mood?]) {
    let reel = FilmReel(mood: mood)
    var saved: [Mood?] = []
    reel.onSave = {
      saved.append($0)
      return saves
    }
    return (reel, { saved })
  }

  @Test func passingFramesSavesOnlyTheOneItStopsOn() {
    let (reel, saved) = reel(mood: nil)
    reel.hold()
    reel.pull(by: 3.2)
    #expect(saved().isEmpty)
    reel.release(velocity: 0, reduceMotion: true)
    #expect(saved() == [.okay])
  }

  @Test func finishingMidTravelSavesTheFrameItWasHeadingFor() {
    let (reel, saved) = reel(mood: .awful)
    reel.wind(to: 5, reduceMotion: false)
    #expect(saved().isEmpty)
    reel.finish()
    #expect(saved() == [.great])
  }

  @Test func stoppingOnTheMoodTheDayHasSavesNothing() {
    let (reel, saved) = reel(mood: .awful)
    reel.wind(to: 2, reduceMotion: true)
    reel.wind(to: 2, reduceMotion: true)
    reel.wind(to: 1, reduceMotion: true)
    #expect(saved() == [.low, .awful])
  }

  @Test func aFailedSaveWindsBackToTheMoodTheDayHas() {
    let (reel, saved) = reel(mood: .low, saves: false)
    reel.wind(to: 5, reduceMotion: true)
    #expect(saved() == [.great])
    #expect(reel.mood == .low)
  }
}
