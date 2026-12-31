import Foundation

enum PhotoStop: Int, CaseIterable {
  case paper, tracing, kept

  var next: Self { Self(rawValue: rawValue + 1) ?? .paper }
}

struct PhotoPull {
  private(set) var pitch: CGFloat
  var outward: CGFloat = 12
  private(set) var stop: PhotoStop
  private(set) var hold: Hold?
  private(set) var flight: Flight?

  init(pitch: CGFloat, stop: PhotoStop = .tracing) {
    self.pitch = pitch
    self.stop = stop
  }

  var position: CGFloat { CGFloat(stop.rawValue) * pitch }
  var moving: Bool { hold != nil || flight != nil }

  struct Hold {
    let start: CGFloat
    let origin: CGFloat
    let rim: CGFloat
    var moved: Bool
    var samples: [(time: TimeInterval, point: CGFloat)]

    func raw(rim: CGFloat) -> CGFloat {
      start + (samples.last!.point - origin) - (rim - self.rim)
    }

    var velocity: CGFloat {
      guard let first = samples.first, let last = samples.last,
            let previous = samples.dropLast().last, last.time - previous.time < 0.09 else { return 0 }
      return max(-2100, min(2100, (last.point - first.point) / max(0.016, last.time - first.time)))
    }
  }

  struct Flight {
    let time: TimeInterval
    let from: CGFloat
    let speed: CGFloat
    let duration: TimeInterval?
  }

  func nearest(_ distance: CGFloat) -> PhotoStop {
    if distance < pitch / 2 { return .paper }
    return distance < 1.5 * pitch ? .tracing : .kept
  }

  mutating func press(_ point: CGFloat, rim: CGFloat, time: TimeInterval) {
    let start = travel(rim: rim, time: time)
    hold = Hold(start: start, origin: point, rim: rim, moved: flight != nil, samples: [(time, point)])
    flight = nil
  }

  mutating func move(_ point: CGFloat, rim: CGFloat, time: TimeInterval) {
    guard var h = hold else { return }
    if h.samples.last?.time != time { h.samples.append((time, point)) }
    while h.samples.count > 2 && h.samples[1].time < time - 0.075 { h.samples.removeFirst() }
    if abs(h.raw(rim: rim) - h.start) > 3 { h.moved = true }
    hold = h
  }

  mutating func release(_ point: CGFloat, rim: CGFloat, time: TimeInterval, reduced: Bool) {
    move(point, rim: rim, time: time)
    guard let hold else { return }
    let speed = hold.moved ? hold.velocity : 0
    let target = hold.moved ? nearest(hold.raw(rim: rim) + 0.15 * speed) : stop.next
    glide(to: target, rim: rim, time: time, speed: speed, duration: reduced ? 0.15 : nil)
  }

  mutating func glide(
    to target: PhotoStop, rim: CGFloat, time: TimeInterval, speed: CGFloat = 0, duration: TimeInterval? = nil
  ) {
    let start = travel(rim: rim, time: time)
    hold = nil
    stop = target
    flight = Flight(time: time, from: start, speed: speed, duration: duration)
  }

  /// Change the step length. A pull or glide goes on to its nearest stop from the same share of the way.
  mutating func resize(pitch: CGFloat, outward: CGFloat, rim: CGFloat, time: TimeInterval, reduced: Bool) {
    let share = travel(rim: rim, time: time) / self.pitch
    if moving {
      stop = saveStop(rim: rim, time: time)
      flight = Flight(time: time, from: share * pitch, speed: 0, duration: flight?.duration ?? (reduced ? 0.15 : nil))
      hold = nil
    }
    self.pitch = pitch
    self.outward = outward
  }

  mutating func finish(at time: TimeInterval) {
    if let flight, time - flight.time >= (flight.duration ?? 0.65) { self.flight = nil }
  }

  func saveStop(rim: CGFloat, time: TimeInterval) -> PhotoStop {
    hold == nil ? stop : nearest(travel(rim: rim, time: time))
  }

  func travel(rim: CGFloat, time: TimeInterval) -> CGFloat {
    if let hold {
      let raw = hold.raw(rim: rim)
      if raw < 0 || raw > 2 * pitch {
        let end = raw < 0 ? 0 : 2 * pitch
        let bound = raw < 0 ? -4 : outward
        guard bound != 0 else { return end }
        let prior = min(0.99999, max(0, (hold.start - end) / bound))
        let distance = (raw - end) / bound
        if distance <= prior { return raw }
        return end + bound * (prior + (1 - prior) * tanh((distance - prior) / (1 - prior)))
      }
      let catchUp = hold.start == position ? 1 : min(1, abs(raw - hold.start) / 12)
      return raw - catchUp * 0.3 * pitch / (2 * .pi) * sin(2 * .pi * raw / pitch)
    }
    guard let flight else { return position }
    let t = max(0, time - flight.time)
    if let duration = flight.duration {
      return flight.from + (position - flight.from) * Self.smooth(t / duration)
    }
    let frequency = 2 * Double.pi / 0.36
    let decay = 0.72 * frequency
    let w = sqrt(frequency * frequency - decay * decay)
    let delta = flight.from - position
    let wave = delta * cos(w * t) + (flight.speed + decay * delta) / w * sin(w * t)
    let x = position + exp(-decay * t) * wave
    if x < 0, flight.from >= 0 { return 4 * tanh(x / 4) }
    if x > 2 * pitch, flight.from <= 2 * pitch, outward > 0 {
      return 2 * pitch + outward * tanh((x - 2 * pitch) / outward)
    }
    return min(2 * pitch + outward, max(-4, x))
  }

  func progress(travel: CGFloat) -> CGFloat {
    var value = travel / pitch
    if let flight {
      let overshoot = travel - position
      if (flight.from < 0 && stop == .paper) || (flight.from > 2 * pitch && stop == .kept) {
        value = CGFloat(stop.rawValue)
      } else if overshoot * (position - flight.from) > 0 {
        value = CGFloat(stop.rawValue) - 0.025 * tanh(overshoot / 3.5)
      }
    }
    return min(2, max(0, value))
  }

  static func smooth(_ t: Double) -> Double {
    let unit = min(1, max(0, t))
    return unit * unit * (3 - 2 * unit)
  }
}
