import Foundation

/// The strip's movement through the gate, in frames. It carries momentum,
/// drags on the sprocket and stops dead when the teeth catch a frame.
struct FilmTravel {
  private enum Motion: Equatable {
    case seated
    case held(from: Double)
    case coasting(velocity: Double)
    case catching(frame: Int, velocity: Double)
    case winding(from: Double, to: Int, elapsed: TimeInterval)
  }

  private static let drag = 3.1
  private static let sprocketDrag = 0.24
  private static let catchSpeed = 2.6
  private static let catchPull = 34.0
  private static let pullLimit = 4.6
  private static let slack = 0.16
  private static let longestStep = 1.0 / 480

  let last: Int
  private(set) var position: Double
  private var motion = Motion.seated
  private var clicked: Int?

  init(frame: Int, last: Int) {
    self.last = last
    position = Double(frame)
    clicked = frame
  }

  /// The frame nearest the gate.
  var frame: Int { min(last, max(0, Int(position.rounded()))) }

  var seated: Bool { motion == .seated }

  var held: Bool {
    if case .held = motion { return true }
    return false
  }

  var moving: Bool {
    switch motion {
    case .seated, .held: false
    case .coasting, .catching, .winding: true
    }
  }

  /// How far the teeth reach into the holes, from 0 to 1.
  var engagement: Double {
    let gap = abs(position - position.rounded())
    let reach = min(1, max(0, 1 - gap / 0.045))
    return reach * reach * (3 - 2 * reach)
  }

  /// Hold the strip where it is, under a finger that has already moved by `frames`.
  mutating func hold(after frames: Double = 0) {
    motion = .held(from: position - frames)
  }

  /// Follow the finger. Returns `true` when a frame clicks into the gate.
  mutating func pull(by frames: Double) -> Bool {
    guard case .held(let start) = motion else { return false }
    let target = start + frames
    let limit = min(Double(last), max(0, target))
    let excess = target - limit
    return move(to: limit + Self.slack * tanh(excess / (2.4 * Self.slack)))
  }

  mutating func release(velocity: Double, reduceMotion: Bool = false) -> Bool {
    guard case .held = motion else { return false }
    if reduceMotion { return seat(frame) }
    motion = .coasting(velocity: velocity)
    return false
  }

  mutating func wind(to target: Int, reduceMotion: Bool = false) -> Bool {
    let target = min(last, max(0, target))
    if reduceMotion || position == Double(target) { return seat(target) }
    motion = .winding(from: position, to: target, elapsed: 0)
    return false
  }

  /// Finish any movement at once, on the frame it would have stopped on.
  mutating func finish() -> Bool {
    if held { return seat(frame) }
    var clicks = false
    while moving {
      if advanceStep(Self.longestStep) { clicks = true }
    }
    return clicks
  }

  /// Advance the movement. Returns the number of frames that clicked.
  mutating func advance(by interval: TimeInterval) -> Int {
    var remaining = min(max(0, interval), 0.1)
    var clicks = 0
    while remaining > 0, moving {
      let step = min(remaining, Self.longestStep)
      if advanceStep(step) { clicks += 1 }
      remaining -= step
    }
    return clicks
  }

  private mutating func advanceStep(_ step: TimeInterval) -> Bool {
    switch motion {
    case .seated, .held:
      return false
    case .coasting(let velocity):
      if abs(velocity) <= Self.catchSpeed || position < 0 || position > Double(last) {
        let target = min(last, max(0, Int((position + velocity * 0.1).rounded())))
        motion = .catching(frame: target, velocity: velocity)
        return false
      }
      let gap = position - position.rounded()
      let grip = 1 - Self.sprocketDrag * exp(-pow(gap / 0.13, 2))
      let next = position + velocity * grip * step
      if next <= 0 || next >= Double(last) { return seat(next <= 0 ? 0 : last) }
      motion = .coasting(velocity: velocity * exp(-Self.drag * step))
      return move(to: next)
    case .catching(let target, let velocity):
      let gap = Double(target) - position
      let direction: Double = gap < 0 ? -1 : 1
      let speed = min(max(velocity * direction, 0) + Self.catchPull * step, max(Self.pullLimit, velocity * direction))
      let next = position + direction * speed * step
      if (Double(target) - next) * direction <= 0 { return seat(target) }
      motion = .catching(frame: target, velocity: speed * direction)
      return move(to: next)
    case .winding(let start, let target, let elapsed):
      let distance = abs(Double(target) - start)
      let time = elapsed + step
      let fraction = time / (0.30 + 0.13 * distance)
      if fraction >= 1 { return seat(target) }
      motion = .winding(from: start, to: target, elapsed: time)
      let eased = fraction * fraction * fraction * (10 + fraction * (6 * fraction - 15))
      return move(to: start + (Double(target) - start) * eased)
    }
  }

  private mutating func seat(_ frame: Int) -> Bool {
    let clicks = move(to: Double(frame))
    motion = .seated
    return clicks
  }

  private mutating func move(to next: Double) -> Bool {
    let crossed = Int(next > position ? next.rounded(.down) : next.rounded(.up))
    let passes = (min(position, next)...max(position, next)).contains(Double(crossed)) && (0...last).contains(crossed)
    let clicks = passes && clicked != crossed
    if clicks { clicked = crossed }
    if let clicked, abs(next - Double(clicked)) > 0.3 { self.clicked = nil }
    position = next
    return clicks
  }
}
