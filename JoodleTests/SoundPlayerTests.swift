import Testing
@testable import Joodle

struct SoundPlayerTests {
  @Test func mixerRequiresAnOutputRateAndAtLeastOneChannel() throws {
    try SoundPlayer.validateOutput(sampleRate: 48000, channels: 1)
    #expect(throws: SoundPlayer.StartupError.unavailableOutput) {
      try SoundPlayer.validateOutput(sampleRate: 0, channels: 1)
    }
    #expect(throws: SoundPlayer.StartupError.unavailableOutput) {
      try SoundPlayer.validateOutput(sampleRate: 48000, channels: 0)
    }
  }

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

  @Test func dismissalAllowsTheSlowestPitchAndTwoOutputBuffers() throws {
    let bank = try SoundBank()
    for effect in [SoundEffect.open, .close, .penDown, .latch] {
      for index in 0..<effect.takes {
        let seconds = Double(bank[effect, index].count) / Double(SoundVoice.sampleRate) / 0.97
        #expect(Duration.seconds(seconds + 0.04) <= SoundPlayer.tail)
      }
    }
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

#if DEBUG && targetEnvironment(simulator)
import AVFoundation
import UIKit

extension SoundPlayerTests {
  @Test func preloadingReadsTheBankWithoutStartingAnAudioSession() {
    var reads = 0
    let player = SoundPlayer(center: NotificationCenter()) {
      reads += 1
      #expect(!Thread.isMainThread)
      return try SoundBank()
    }
    #expect(!player.hasBank)
    player.preload()
    player.preload()
    #expect(player.hasBank)
    #expect(reads == 1)
    #expect(!player.isRunning)
  }

  @Test func aFailedStartWaitsForASystemEventOrAnotherScreen() {
    let center = NotificationCenter()
    var attempts = 0
    let player = SoundPlayer(center: center) {
      attempts += 1
      throw CocoaError(.fileReadCorruptFile)
    }
    let screen = UUID()
    player.setScreen(screen, active: true)
    player.setScreen(screen, active: true)
    for _ in 0..<120 {
      player.move(.pen, speed: 300)
      player.play(.penDown)
      player.play(.zoom, tick: true)
    }
    #expect(!player.isRunning)
    #expect(attempts == 1)
    center.post(name: AVAudioSession.routeChangeNotification, object: nil)
    #expect(!player.isRunning)
    #expect(attempts == 2)
    player.setScreen(UUID(), active: true)
    #expect(!player.isRunning)
    #expect(attempts == 3)
  }

  @Test func becomingActiveRecoversWhenTheInterruptionEndWasMissed() {
    let center = NotificationCenter()
    let player = SoundPlayer(center: center)
    let canvas = UUID()
    player.setScreen(canvas, active: true)
    #expect(player.isRunning)
    center.post(name: AVAudioSession.interruptionNotification, object: nil,
                userInfo: [AVAudioSessionInterruptionTypeKey: AVAudioSession.InterruptionType.began.rawValue])
    #expect(!player.isRunning)
    center.post(name: UIApplication.willResignActiveNotification, object: nil)
    center.post(name: UIApplication.didBecomeActiveNotification, object: nil)
    #expect(player.isRunning)
    player.setScreen(canvas, active: false)
    #expect(!player.isRunning)
  }

  @Test func interruptionsAndBackgroundingPreventRouteChangesFromRestartingAudio() {
    let center = NotificationCenter()
    let player = SoundPlayer(center: center)
    let canvas = UUID()
    let book = UUID()
    func interrupt(_ type: AVAudioSession.InterruptionType) {
      center.post(name: AVAudioSession.interruptionNotification, object: nil,
                  userInfo: [AVAudioSessionInterruptionTypeKey: type.rawValue])
    }
    func changeRoute() {
      center.post(name: AVAudioSession.routeChangeNotification, object: nil,
                  userInfo: [AVAudioSessionRouteChangeReasonKey: AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue])
    }

    changeRoute()
    #expect(!player.isRunning)
    player.setScreen(canvas, active: true)
    player.setScreen(book, active: true)
    player.setScreen(canvas, active: false)
    #expect(player.isRunning)
    #expect(AVAudioSession.sharedInstance().category == .ambient)
    let original = player.currentEngine
    changeRoute()
    #expect(player.currentEngine === original)
    player.move(.pen, speed: 400)
    interrupt(.began)
    #expect(!player.isRunning)
    changeRoute()
    #expect(!player.isRunning)
    interrupt(.ended)
    #expect(player.isRunning)
    player.move(.eraser, speed: 300)
    interrupt(.began)
    center.post(name: UIApplication.willResignActiveNotification, object: nil)
    interrupt(.ended)
    #expect(!player.isRunning)
    center.post(name: UIApplication.didBecomeActiveNotification, object: nil)
    #expect(player.isRunning)
    center.post(name: UIApplication.willResignActiveNotification, object: nil)
    #expect(!player.isRunning)
    changeRoute()
    #expect(!player.isRunning)
    center.post(name: UIApplication.didBecomeActiveNotification, object: nil)
    #expect(player.isRunning)
    interrupt(.began)
    center.post(name: AVAudioSession.mediaServicesWereResetNotification, object: nil)
    #expect(player.isRunning)
    player.move(.strip, speed: 100)
    player.setScreen(book, active: false)
    #expect(!player.isRunning)
    changeRoute()
    #expect(!player.isRunning)
  }
}
#endif
