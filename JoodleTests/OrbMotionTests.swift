import SwiftUI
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

  @Test func theViewChangesThreeQuartersIntoTheTurn() {
    let (motion, log) = motion()
    motion.turnOver(reduceMotion: false)
    run(motion) { #expect(log().changes.isEmpty == ($0.position <= 0.75)) }
  }

  @Test func aSecondTapAddsAnotherHalfTurnInTheSameDirection() {
    let (motion, log) = motion()
    motion.turnOver(reduceMotion: false)
    run(motion, frames: 30)
    let before = motion.turn.position
    #expect(motion.turn.showsMoods)
    motion.turnOver(reduceMotion: false)
    #expect(motion.turn.position == before)
    var furthest = before
    run(motion) { furthest = max(furthest, $0.position) }
    #expect(furthest > 1.99)
    #expect(motion.turn.position == 0, "Two half turns end where they began")
    #expect(log().changes == [true, false])
    #expect(log().settles == 1)
  }

  @Test(arguments: [3, 25]) func theSecondTapOfADoubleTapNeverChangesTheView(frames: Int) {
    let (motion, log) = motion()
    motion.turnOver(reduceMotion: false)
    run(motion, frames: frames)
    #expect((0.01..<0.75).contains(motion.turn.position))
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

  @Test func theBallNeverTurnsBack() {
    let (motion, _) = motion()
    motion.turnOver(reduceMotion: false)
    var previous = 0.0
    func check(_ turn: OrbTurn) {
      guard turn.isMoving else { return }
      #expect(turn.position > previous)
      previous = turn.position
    }
    run(motion, frames: 20, each: check)
    motion.turnOver(reduceMotion: false)
    run(motion, each: check)
    #expect(previous < 2)
  }

  /// Return how much is drawn in the given rows of the ball's picture, by default in all of them.
  private func ink(at position: Double, shading: Double = 0, rows: Range<Int>? = nil) throws -> Int {
    let image = try #require(ImageRenderer(content: MoodOrb(position: position, shading: shading)).cgImage)
    return try (rows ?? 0..<image.height).reduce(0) { sum, y in
      try sum + (0..<image.width).reduce(0) { try $0 + Int(image.pixel(atX: $1, y: y)[3]) }
    }
  }

  @Test func noIconShowsWhileTheBallIsEdgeOn() throws {
    #expect(try ink(at: 0) > 0)
    #expect(try ink(at: 0.45) == 0)
    #expect(try ink(at: 0.55) == 0)
    #expect(try ink(at: 1) > 0)
  }

  @Test func anIconOnItsWayBehindLeavesTheTopOfTheBallEmpty() throws {
    let middle = Int(MoodOrb.side / 2)
    #expect(try ink(at: 0.38, rows: 0..<middle) == 0)
    #expect(try ink(at: 0.38, rows: middle..<2 * middle) > 0)
  }

  @Test func theShadingStaysInsideTheBall() throws {
    let image = try #require(ImageRenderer(content: MoodOrb(position: 0.5, shading: 1)).cgImage)
    #expect(try image.pixel(atX: 2, y: 2)[3] == 0)
  }

  @Test func theBallIsShadedOnlyWhileItTurns() throws {
    #expect(try ink(at: 0, shading: 1) == ink(at: 0))
    #expect(try ink(at: 0.5, shading: 1) > 0)
    #expect(try ink(at: 1, shading: 1) == ink(at: 1))
  }

  @Test func thePictureForTheSensorBarShowsTheSideInFront() throws {
    /// Return whether the smile's lowest point is drawn. The mushroom's stem is empty there.
    func smiles(at position: Double) throws -> Bool {
      let image = try #require(MoodOrb.picture(at: position, scale: 1)?.cgImage)
      return try (5...6).contains { try image.pixel(atX: image.width / 2, y: image.height / 2 + $0)[3] > 150 }
    }
    #expect(try !smiles(at: 0))
    #expect(try smiles(at: 1))
    #expect(try !smiles(at: 2))
    #expect(MoodOrb.picture(at: 0, scale: 1)?.renderingMode == .alwaysTemplate)
  }

  @Test func aLongPauseBetweenFramesDoesNotThrowTheBallPastItsSide() {
    let (motion, _) = motion()
    motion.turnOver(reduceMotion: false)
    motion.advance(by: 5)
    #expect(motion.turn.position < 1)
  }
}
