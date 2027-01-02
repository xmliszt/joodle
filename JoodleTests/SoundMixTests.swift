import Testing
@testable import Joodle

struct SoundMixTests {
  @Test func delayedHitsAndTicksExpireAfterThreeTenthsOfASecond() {
    var picker = SoundVariation()
    #expect(picker.level(tick: false, requestedAt: 0, now: 0.3) == 1)
    #expect(picker.level(tick: false, requestedAt: 0, now: 0.301) == nil)
    #expect(picker.level(tick: true, requestedAt: 0, now: 0.301) == nil)
    #expect(picker.level(tick: true, requestedAt: 0.01, now: 0.301) == 1)
  }

  @Test func movingSoundsRestBlendAndSaturate() {
    for motion in SoundMotion.allCases {
      let rest = motion.gains(speed: 0)
      let negative = motion.gains(speed: -1)
      #expect(negative.0 == 0 && negative.1 == 0)
      let slow = motion.gains(speed: 50)
      let middle = motion.gains(speed: 400)
      let fast = motion.gains(speed: 1200)
      #expect(rest.0 == 0 && rest.1 == 0)
      #expect(slow.0 > slow.1 && slow.1 > 0)
      #expect(middle.0 == middle.1 && middle.0 > slow.0)
      #expect(fast.0 == 0 && fast.1 == 1)
    }
    #expect(SoundMotion.pen.layers.0 == .penSlow)
    #expect(SoundMotion.pen.layers.1 == .penFast)
  }

  @Test func rapidTicksSoftenAndIgnoredCrossingsDoNotExtendTheLimit() {
    var picker = SoundVariation()
    #expect(picker.level(tick: true, requestedAt: 0, now: 0) == 1)
    #expect(picker.level(tick: true, requestedAt: 0.029, now: 0.029) == nil)
    #expect(picker.level(tick: true, requestedAt: 0.030, now: 0.030) == 0.45)
    #expect(picker.level(tick: true, requestedAt: 0.130, now: 0.130) == 0.8)
    #expect(picker.level(tick: true, requestedAt: 1, now: 1) == 1)
  }

  @Test func eachEffectAvoidsItsOwnPreviousTake() {
    var picker = SoundVariation()
    var previous: [SoundEffect: Int] = [:]
    for _ in 0..<20 {
      for sound in SoundEffect.allCases {
        let index = picker.take(sound)
        #expect(index != previous[sound])
        #expect((0..<sound.takes).contains(index))
        previous[sound] = index
      }
    }
  }

  private func render(_ voice: inout SoundVoice, frames: Int) -> [Float] {
    var output = [Float](repeating: 0, count: frames)
    output.withUnsafeMutableBufferPointer { voice.mix(into: $0) }
    return output
  }

  @Test func aSilentVoiceDoesNotReadSamplesOrAdvanceTheLoop() {
    var voice = SoundVoice()
    #expect(render(&voice, frames: 1) == [0])
    voice.move([1, -1], gain: 1)
    _ = render(&voice, frames: 500)
    voice.move([1, -1], gain: 0)
    _ = render(&voice, frames: 600)
    voice.move([1, -1], gain: 1)
    #expect(render(&voice, frames: 1)[0] < 0)
  }

  @Test func contactInterpolatesPitchAndEndsOnce() {
    var voice = SoundVoice()
    voice.play([0, 1, 0], gain: 0.5, pitch: 0.5)
    #expect(render(&voice, frames: 8) == [0, 0.25, 0.5, 0.25, 0, 0, 0, 0])
    #expect(!voice.active)
    #expect(render(&voice, frames: 1) == [0])
  }

  @Test func restingFingerFadesEvenWithoutAnEndEvent() {
    var voice = SoundVoice()
    voice.move([1, 1], gain: 1)
    let samples = render(&voice, frames: 1920)
    #expect(samples[0] > 0 && samples[0] < 0.01)
    #expect(samples[1199] == 1)
    #expect(samples[1350] > 0 && samples[1350] < 1)
    #expect(samples[1500...].allSatisfy { $0 == 0 })
    #expect(!voice.active)
  }

  @Test func aSpeedChangeKeepsTheLoopPositionAndLiftFadesEarlierThanRest() {
    var voice = SoundVoice()
    voice.move([1, -1], gain: 1)
    _ = render(&voice, frames: 1101)
    voice.move([1, -1], gain: 0.5)
    let moving = render(&voice, frames: 500)
    #expect(moving[0] < -0.99)
    #expect(moving.last == 0.5)
    voice.move([1, -1], gain: 0)
    let ending = render(&voice, frames: 301)
    #expect(ending[0] < -0.49)
    #expect(ending.last == 0)
    #expect(!voice.active)
  }
}
