import AVFoundation
import os
import QuartzCore
import UIKit

struct SoundBank {
  private let clips: [SoundEffect: [[Float]]]

  init(bundle: Bundle = .main) throws {
    let pairs = try SoundEffect.allCases.map { effect in
      let takes = try (1...effect.takes).map { take in
        guard let url = bundle.url(forResource: "\(effect.rawValue)-\(take)", withExtension: "wav") else {
          throw CocoaError(.fileNoSuchFile)
        }
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        guard format.sampleRate == Double(SoundVoice.sampleRate), format.channelCount == 1,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(file.length)),
              let data = buffer.floatChannelData else { throw CocoaError(.fileReadCorruptFile) }
        try file.read(into: buffer)
        guard buffer.frameLength > 0 else { throw CocoaError(.fileReadCorruptFile) }
        return Array(UnsafeBufferPointer(start: data[0], count: Int(buffer.frameLength)))
      }
      return (effect, takes)
    }
    clips = Dictionary(uniqueKeysWithValues: pairs)
  }

  subscript(_ sound: SoundEffect, _ take: Int) -> [Float] { clips[sound]![take] }
}

struct SoundMixer {
  private var hits = Array(repeating: SoundVoice(), count: 12)
  private var layers = Array(repeating: SoundVoice(), count: SoundMotion.allCases.count * 2)

  mutating func play(_ clip: [Float], gain: Float, pitch: Double) {
    guard let index = hits.firstIndex(where: { !$0.active }) else { return }
    hits[index].play(clip, gain: gain, pitch: pitch)
  }

  mutating func move(_ motion: SoundMotion, speed: CGFloat, bank: SoundBank) {
    let gains = motion.gains(speed: speed)
    let index = motion.rawValue * 2
    layers[index].move(bank[motion.layers.0, 0], gain: gains.0)
    layers[index + 1].move(bank[motion.layers.1, 1], gain: gains.1)
  }

  mutating func render(_ output: UnsafeMutableBufferPointer<Float>) {
    output.update(repeating: 0)
    for i in hits.indices where hits[i].active { hits[i].mix(into: output) }
    for i in layers.indices where layers[i].active { layers[i].mix(into: output) }
  }
}

final class SoundPlayer: NSObject {
  private let queue = DispatchQueue(label: "dev.liyuxuan.joodle.sound", qos: .userInteractive)
  private var engine: AVAudioEngine?
  private let loadBank: () throws -> SoundBank
  private var bank: SoundBank?
  private var mix = OSAllocatedUnfairLock(initialState: SoundMixer())
  private var variation = SoundVariation()
  private var screens: Set<UUID> = []
  private var suspended = false
  private var interrupted = false
  private let log = Logger(subsystem: "dev.liyuxuan.joodle", category: "Sound")

  init(center: NotificationCenter = .default, loadBank: @escaping () throws -> SoundBank = { try SoundBank() }) {
    self.loadBank = loadBank
    super.init()
    center.addObserver(self, selector: #selector(resume), name: UIApplication.didBecomeActiveNotification, object: nil)
    center.addObserver(self, selector: #selector(suspend), name: UIApplication.willResignActiveNotification, object: nil)
    center.addObserver(self, selector: #selector(interruption), name: AVAudioSession.interruptionNotification, object: nil)
    center.addObserver(self, selector: #selector(reset), name: AVAudioSession.mediaServicesWereResetNotification, object: nil)
    center.addObserver(self, selector: #selector(route), name: AVAudioSession.routeChangeNotification, object: nil)
    center.addObserver(self, selector: #selector(configuration), name: .AVAudioEngineConfigurationChange, object: nil)
  }

  #if DEBUG
  var currentEngine: AVAudioEngine? { queue.sync { engine } }
  var hasBank: Bool { queue.sync { bank != nil } }
  var isRunning: Bool { queue.sync { engine?.isRunning == true } }
  #endif

  func preload() {
    queue.async(qos: .utility, flags: .enforceQoS) { [self] in
      guard bank == nil else { return }
      guard let loaded = try? loadBank() else { return }
      bank = loaded
      #if DEBUG
      log.debug("preloaded \(CACurrentMediaTime())")
      #endif
    }
  }

  func setScreen(_ id: UUID, active: Bool) {
    queue.async { [self] in
      if active {
        if screens.insert(id).inserted { start() }
      } else if screens.remove(id) != nil {
        if screens.isEmpty {
          stop()
          try? AVAudioSession.sharedInstance().setActive(false)
        }
      }
    }
  }

  @objc private func suspend(_ note: Notification) {
    queue.async { [self] in
      suspended = true
      stop()
    }
  }

  @objc private func resume(_ note: Notification) {
    queue.async { [self] in
      suspended = false
      interrupted = false
      start()
    }
  }

  @objc private func interruption(_ note: Notification) {
    let began = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue
    queue.async { [self] in
      interrupted = began
      stop()
      if !began { start() }
    }
  }

  @objc private func configuration(_ note: Notification) {
    let source = note.object as? AVAudioEngine
    queue.async { [self] in
      guard let engine, engine === source else { return }
      stop()
      start()
    }
  }

  @objc private func route(_ note: Notification) {
    guard note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt != AVAudioSession.RouteChangeReason.categoryChange.rawValue else { return }
    queue.async { [self] in start() }
  }

  @objc private func reset(_ note: Notification) {
    queue.async { [self] in
      interrupted = false
      stop()
      start()
    }
  }

  private func stop() {
    guard let running = engine else { return }
    running.stop()
    #if DEBUG
    log.debug("stopped \(CACurrentMediaTime())")
    #endif
    engine = nil
    mix = OSAllocatedUnfairLock(initialState: SoundMixer())
  }

  enum StartupError: Error { case unavailableOutput }

  static func validateOutput(sampleRate: Double, channels: AVAudioChannelCount) throws {
    guard sampleRate > 0, channels > 0 else { throw StartupError.unavailableOutput }
  }

  private func start() {
    guard !screens.isEmpty, !suspended, !interrupted, engine == nil else { return }
    do {
      if bank == nil { bank = try loadBank() }
      let session = AVAudioSession.sharedInstance()
      try session.setCategory(.ambient)
      try session.setActive(true)
      let engine = AVAudioEngine()
      let output = engine.outputNode.outputFormat(forBus: 0)
      try Self.validateOutput(sampleRate: output.sampleRate, channels: output.channelCount)
      let format = AVAudioFormat(standardFormatWithSampleRate: Double(SoundVoice.sampleRate), channels: 1)!
      let source = AVAudioSourceNode(format: format) { [mix] _, _, frames, buffers in
        let data = buffers.pointee.mBuffers.mData!.assumingMemoryBound(to: Float.self)
        mix.withLock { $0.render(UnsafeMutableBufferPointer(start: data, count: Int(frames))) }
        return noErr
      }
      engine.attach(source)
      engine.connect(source, to: engine.mainMixerNode, format: format)
      #if DEBUG && targetEnvironment(simulator)
      let environment = ProcessInfo.processInfo.environment
      if environment["JOODLE_MUTE_OUTPUT"] == "1" || environment["XCTestConfigurationFilePath"] != nil {
        engine.mainMixerNode.outputVolume = 0
      }
      #endif
      engine.prepare()
      try engine.start()
      self.engine = engine
      #if DEBUG
      log.debug("ready \(CACurrentMediaTime()) buffer \(session.ioBufferDuration) latency \(session.outputLatency)")
      #endif
    } catch {
      log.error("Cannot prepare sound effects: \(error)")
    }
  }

  static let tail: Duration = .milliseconds(520)

  func waitForScheduling() async {
    await withCheckedContinuation { continuation in
      queue.async { continuation.resume() }
    }
  }

  func play(_ effect: SoundEffect, tick: Bool = false) {
    let time = CACurrentMediaTime()
    queue.async { [self] in
      guard engine != nil, let bank,
            let level = variation.level(tick: tick, requestedAt: time, now: CACurrentMediaTime()) else { return }
      let take = variation.take(effect)
      let pitch = Double.random(in: 0.97...1.03)
      let gain = level * pow(10, Float.random(in: -1.5...1.5) / 20)
      let clip = bank[effect, take]
      mix.withLock { $0.play(clip, gain: gain, pitch: pitch) }
      #if DEBUG
      log.debug("\(time) \(effect.rawValue, privacy: .public) \(take + 1) \(gain) \(pitch)")
      #endif
    }
  }

  func move(_ motion: SoundMotion, speed: CGFloat) {
    queue.async { [self] in
      guard engine != nil, let bank else { return }
      mix.withLock { $0.move(motion, speed: speed, bank: bank) }
      #if DEBUG
      let gains = motion.gains(speed: speed)
      log.debug("\(CACurrentMediaTime()) \(motion.layers.0.rawValue, privacy: .public) 1 \(gains.0) 1")
      log.debug("\(CACurrentMediaTime()) \(motion.layers.1.rawValue, privacy: .public) 2 \(gains.1) 1")
      #endif
    }
  }
}
