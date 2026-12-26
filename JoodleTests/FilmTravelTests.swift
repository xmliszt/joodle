import Testing
@testable import Joodle

struct FilmTravelTests {
  private let step = 1.0 / 120

  private func run(_ travel: inout FilmTravel, limit: Double = 6) -> (clicks: Int, path: [Double], seconds: Double) {
    var clicks = 0
    var path = [travel.position]
    var seconds = 0.0
    while travel.moving, seconds < limit {
      clicks += travel.advance(by: step)
      path.append(travel.position)
      seconds += step
    }
    return (clicks, path, seconds)
  }

  @Test func theStripFollowsTheFingerExactlyBetweenItsEnds() {
    var travel = FilmTravel(frame: 3, last: 5)
    travel.hold()
    for offset in [0.013, 0.2, -0.41, -1.7, 1.99] {
      _ = travel.pull(by: offset)
      #expect(abs(travel.position - (3 + offset)) < 1e-12)
    }
  }

  @Test func theStripStopsWithinItsSlackPastEitherEnd() {
    var travel = FilmTravel(frame: 0, last: 5)
    travel.hold()
    _ = travel.pull(by: -4)
    #expect(travel.position < 0 && travel.position >= -0.16)
    _ = travel.pull(by: 9)
    #expect(travel.position > 5 && travel.position <= 5.16)
    _ = travel.release(velocity: 0)
    _ = run(&travel)
    #expect(travel.position == 5)
  }

  @Test(arguments: [(-14.0, 0), (-4.0, 1), (0.0, 2), (4.0, 3), (8.0, 4), (40.0, 5)])
  func aFlickCoastsAndSeatsWithoutTurningBack(velocity: Double, frame: Int) {
    var travel = FilmTravel(frame: 2, last: 5)
    travel.hold()
    _ = travel.release(velocity: velocity)
    let result = run(&travel)
    #expect(travel.seated)
    #expect(travel.position == Double(frame))
    #expect(result.seconds < 2)
    let sorted = velocity < 0 ? result.path.sorted(by: >) : result.path.sorted()
    #expect(result.path == sorted)
    #expect(result.clicks == abs(frame - 2))
  }

  @Test func aSlowReleaseReturnsToTheNearestFrame() {
    var travel = FilmTravel(frame: 2, last: 5)
    travel.hold()
    _ = travel.pull(by: 0.4)
    _ = travel.release(velocity: 0)
    let result = run(&travel)
    #expect(result.clicks == 1)
    #expect(travel.position == 2)
  }

  @Test func windingToAFrameClicksOncePerFramePassed() {
    var travel = FilmTravel(frame: 0, last: 5)
    _ = travel.wind(to: 4)
    let result = run(&travel)
    #expect(result.clicks == 4)
    #expect(result.path == result.path.sorted())
    #expect(travel.position == 4)
  }

  @Test func aTremorAroundASeatedFrameStaysSilent() {
    var travel = FilmTravel(frame: 2, last: 5)
    travel.hold()
    let clicks = [0.05, -0.05, 0.1, 0, -0.2, 0].map { travel.pull(by: $0) }
    #expect(!clicks.contains(true))
  }

  @Test func theTeethEngageOnlyAtAFrame() {
    var travel = FilmTravel(frame: 2, last: 5)
    #expect(travel.engagement == 1)
    travel.hold()
    _ = travel.pull(by: 0.5)
    #expect(travel.engagement == 0)
  }

  @Test func reduceMotionSeatsAtOnce() {
    var travel = FilmTravel(frame: 1, last: 5)
    let wound = travel.wind(to: 4, reduceMotion: true)
    #expect(wound)
    #expect(travel.seated && travel.position == 4)
    travel.hold()
    _ = travel.pull(by: -1.4)
    let released = travel.release(velocity: -20, reduceMotion: true)
    #expect(released)
    #expect(travel.seated && travel.position == 3)
  }

  @Test func finishingSeatsTheFrameTheStripWasHeadingFor() {
    var travel = FilmTravel(frame: 0, last: 5)
    _ = travel.wind(to: 5)
    _ = travel.advance(by: 0.05)
    let clicked = travel.finish()
    #expect(clicked)
    #expect(travel.seated && travel.position == 5)
  }

  @Test func catchingTheStripMidTravelHoldsItWhereItIs() {
    var travel = FilmTravel(frame: 0, last: 5)
    _ = travel.wind(to: 5)
    _ = travel.advance(by: 0.09)
    let caught = travel.position
    travel.hold()
    #expect(!travel.moving)
    _ = travel.pull(by: 0)
    #expect(travel.position == caught)
  }
}
