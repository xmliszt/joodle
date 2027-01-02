import Foundation

enum SoundEffect: String, CaseIterable {
  case penDown = "pen-down", shutter, cameraOn = "camera-on", flap, zoom, ring
  case pack, bump, pageSlow = "page-slow", pageFast = "page-fast", peel, place
  case motor, stop, frame, latch, open, close
  case penSlow = "pen-slow", penFast = "pen-fast", eraser, strip, cut

  var takes: Int {
    switch self {
    case .zoom, .ring, .frame, .bump, .penDown: 4
    default: 2
    }
  }
}

enum SoundMotion: Int, CaseIterable {
  case pen, eraser, strip, cut

  var layers: (SoundEffect, SoundEffect) {
    switch self {
    case .pen: (.penSlow, .penFast)
    case .eraser: (.eraser, .eraser)
    case .strip: (.strip, .strip)
    case .cut: (.cut, .cut)
    }
  }

  func gains(speed: CGFloat) -> (Float, Float) {
    let amount = Float(min(1, max(0, speed / 800)))
    let level = sqrt(amount)
    return (level * sqrt(1 - amount), level * sqrt(amount))
  }
}

struct SoundVariation {
  private var previous: [SoundEffect: Int] = [:]
  private var lastTick = -Double.infinity

  mutating func take(_ sound: SoundEffect) -> Int {
    let last = previous[sound] ?? 0
    let next = (last + Int.random(in: 1..<sound.takes)) % sound.takes
    previous[sound] = next
    return next
  }

  mutating func level(tick: Bool, requestedAt time: Double, now: Double) -> Float? {
    guard now - time <= 0.3 else { return nil }
    guard tick else { return 1 }
    let gap = time - lastTick
    guard gap >= 0.030 else { return nil }
    lastTick = time
    return Float(min(1, 0.3 + gap * 5))
  }
}

/// One voice keeps its position while speed changes. The audio clock expires stale movement.
struct SoundVoice {
  static let sampleRate = 24_000
  private var samples: [Float] = []
  private var position = 0.0
  private var pitch = 1.0
  private var gain: Float = 0
  private var target: Float = 0
  private var remaining = 0
  private var ramp = 0
  private var looping = false

  var active: Bool { gain != 0 || target != 0 }

  mutating func play(_ clip: [Float], gain: Float, pitch: Double) {
    samples = clip
    position = 0
    self.pitch = pitch
    self.gain = gain
    target = gain
    looping = false
  }

  mutating func move(_ clip: [Float], gain: Float) {
    samples = clip
    looping = true
    target = gain
    remaining = Self.sampleRate / 20
    ramp = Self.sampleRate / 80
  }

  mutating func mix(into output: UnsafeMutableBufferPointer<Float>) {
    guard active else { return }
    for index in output.indices {
      if looping {
        if remaining == 0 {
          target = 0
          ramp = Self.sampleRate / 80
        }
        remaining -= 1
        if ramp > 0 {
          gain += (target - gain) / Float(ramp)
          ramp -= 1
        }
        if gain == 0 { return }
      }
      let base = Int(position)
      let sample = samples[base]
      let next = samples[min(base + 1, samples.count - 1)]
      output[index] += (sample + Float(position - Double(base)) * (next - sample)) * gain
      position += pitch
      if position >= Double(samples.count) {
        position = 0
        if !looping {
          gain = 0
          target = 0
          return
        }
      }
    }
  }
}
