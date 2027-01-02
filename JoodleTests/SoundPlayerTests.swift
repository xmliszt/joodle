import Testing
@testable import Joodle

struct SoundPlayerTests {
  @Test func everyBundledTakeDecodesAtTheMixerRate() throws {
    let bank = try SoundBank()
    var bytes = 0
    for effect in SoundEffect.allCases {
      for index in 0..<effect.takes {
        let samples = bank[effect, index]
        #expect(samples.firstIndex { abs($0) > 0.0001 } ?? samples.count <= 120)
        bytes += samples.count * 2 + 44
      }
    }
    #expect(bytes < 3_000_000)
  }

  @Test func simultaneousHitsMixWithMovementAndIdleBuffersAreCleared() throws {
    let bank = try SoundBank()
    var mixer = SoundMixer()
    mixer.play([0.2], gain: 1, pitch: 1)
    mixer.play([0.3], gain: 1, pitch: 1)
    var output = [Float](repeating: 1, count: 2048)
    output.withUnsafeMutableBufferPointer { mixer.render($0) }
    #expect(output[0] == 0.5)
    #expect(output.dropFirst().allSatisfy { $0 == 0 })
    for motion in SoundMotion.allCases {
      mixer.move(motion, speed: 500, bank: bank)
      output.withUnsafeMutableBufferPointer { mixer.render($0) }
      #expect(output.contains { $0 != 0 })
      #expect(output.suffix(500).allSatisfy { $0 == 0 })
    }
  }
}
