import Testing

@testable import Joodle

@MainActor
struct OrbMotionTests {
  private struct Log {
    var changes: [Bool] = []
    var settles = 0
  }

  private func motion(showsMoods: Bool = false) -> (motion: OrbMotion, log: () -> Log) {
    let motion = OrbMotion(showsMoods: showsMoods)
    var log = Log()
    motion.onChange = { log.changes.append($0) }
    motion.onSettle = { log.settles += 1 }
    return (motion, { log })
  }

  private func run(_ motion: OrbMotion, frames: Int = 600, each: (OrbTurn) -> Void = { _ in }) {
    for _ in 0..<frames where motion.turn.isMoving {
      motion.advance(by: 1.0 / 120)
      each(motion.turn)
    }
  }

  @Test(arguments: [false, true])
  func aTapTurnsToTheOtherSideAndSettlesOnce(showsMoods: Bool) {
    let (motion, log) = motion(showsMoods: showsMoods)
    motion.turnOver(reduceMotion: false)
    #expect(log().changes.isEmpty)
    run(motion)
    #expect(motion.turn.position == (showsMoods ? 0 : 1))
    #expect(log().changes == [!showsMoods])
    #expect(log().settles == 1)
  }

  @Test func theViewChangesAsTheBallPassesHalfway() {
    let (motion, log) = motion()
    motion.turnOver(reduceMotion: false)
    run(motion) { #expect(log().changes.isEmpty == ($0.position <= 0.5)) }
  }

  @Test func aSecondTapTurnsBackFromWhereTheBallIs() {
    let (motion, log) = motion()
    motion.turnOver(reduceMotion: false)
    run(motion, frames: 30)
    let before = motion.turn.position
    #expect(motion.turn.showsMoods)
    motion.turnOver(reduceMotion: false)
    #expect(motion.turn.position == before)
    motion.advance(by: 1.0 / 120)
    #expect(motion.turn.position > before, "The ball keeps its speed for a moment")
    run(motion)
    #expect(motion.turn.position == 0)
    #expect(log().changes == [true, false])
    #expect(log().settles == 1)
  }

  @Test(arguments: [3, 15]) func aSecondTapBeforeHalfwayNeverChangesTheView(frames: Int) {
    let (motion, log) = motion()
    motion.turnOver(reduceMotion: false)
    run(motion, frames: frames)
    #expect(motion.turn.position < 0.5)
    motion.turnOver(reduceMotion: false)
    run(motion)
    #expect(motion.turn.position == 0)
    #expect(log().changes.isEmpty)
  }

  @Test func reduceMotionSkipsTheTurn() {
    let (motion, log) = motion()
    motion.turnOver(reduceMotion: true)
    #expect(!motion.turn.isMoving)
    #expect(motion.turn.position == 1)
    #expect(log().changes == [true])
    #expect(log().settles == 1)
  }

  @Test func leavingTheScreenMidTurnStillChangesTheViewWithoutAHaptic() {
    let (motion, log) = motion()
    motion.turnOver(reduceMotion: false)
    motion.finish()
    #expect(motion.turn.position == 1)
    #expect(log().changes == [true])
    #expect(log().settles == 0)
  }

  @Test func aViewChangedElsewhereMovesTheBallUnlessThatSideIsInFront() {
    let (motion, _) = motion()
    motion.show(true)
    #expect(motion.turn.position == 1)
    motion.turnOver(reduceMotion: false)
    motion.show(true)
    #expect(motion.turn.isMoving)
  }

  @Test func aBallAtRestNeverSettlesAgain() {
    let (motion, log) = motion()
    motion.advance(by: 1.0 / 120)
    #expect(log().settles == 0)
  }

  @Test func theBallDoesNotStopWhileItSwingsPastItsSide() {
    let (motion, _) = motion()
    motion.turnOver(reduceMotion: false)
    var furthest = 0.0
    while motion.turn.isMoving {
      motion.advance(by: 1.0 / 2000)
      furthest = max(furthest, motion.turn.position)
    }
    #expect(furthest > 1.01)
  }

  @Test func thePictureForTheSensorBarShowsTheSideInFront() throws {
    /// Return whether the smile's lowest point is drawn. The mushroom's stem is empty there.
    func smiles(at position: Double) throws -> Bool {
      let orb = MoodOrb(position: position, look: .init(dark: false, moreContrast: false, opaque: false))
      let image = try #require(orb.picture(scale: 1)?.cgImage)
      return try (4...5).contains { try image.pixel(atX: image.width / 2, y: image.height / 2 + $0)[3] > 150 }
    }
    #expect(try !smiles(at: 0))
    #expect(try smiles(at: 1))
  }

  @Test func aLongPauseBetweenFramesDoesNotThrowTheBallPastItsSide() {
    let (motion, _) = motion()
    motion.turnOver(reduceMotion: false)
    motion.advance(by: 5)
    #expect(motion.turn.position < 1)
  }
}
