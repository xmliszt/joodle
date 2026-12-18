import SwiftUI

struct StickerSimulation {
  struct Body: Equatable {
    var center: CGPoint
    var velocity = CGPoint.zero
  }

  static let horizontal: ClosedRange<CGFloat> = 0.265...0.735
  static let vertical: ClosedRange<CGFloat> = 0.345...0.775
  private(set) var bodies: [Body] = []
  private var cooldown: TimeInterval = 0

  mutating func resize(count: Int) {
    bodies = Array(bodies.prefix(count))
    let pile = StickerPile(gravity: .zero)
    while bodies.count < count {
      let point = pile.center(index: bodies.count, count: count)
      bodies.append(Body(center: CGPoint(x: point.x, y: point.y)))
    }
  }

  mutating func advance(gravity: CGPoint, elapsed: TimeInterval) -> Bool {
    guard elapsed > 0, elapsed.isFinite else { return false }
    let duration = min(elapsed, 1 / 24)
    let steps = Int(ceil(duration * 120))
    let dt = duration / Double(steps)
    cooldown -= duration
    var impact: CGFloat = 0
    for _ in 0..<steps {
      for index in bodies.indices {
        var body = bodies[index]
        body.velocity.x = velocity(body.velocity.x, gravity: gravity.x, dt: dt)
        body.velocity.y = velocity(body.velocity.y, gravity: gravity.y, dt: dt)
        body.center.x += body.velocity.x * dt
        body.center.y += body.velocity.y * dt
        bodies[index] = body
      }
      for _ in 0..<3 {
        separate()
        for index in bodies.indices {
          var body = bodies[index]
          let x = collide(&body.center.x, speed: &body.velocity.x, bounds: Self.horizontal)
          let y = collide(&body.center.y, speed: &body.velocity.y, bounds: Self.vertical)
          impact = max(impact, x, y)
          bodies[index] = body
        }
      }
    }
    guard impact > 0.9, cooldown <= 0 else { return false }
    cooldown = 0.28
    return true
  }

  private func velocity(_ speed: CGFloat, gravity: CGFloat, dt: CGFloat) -> CGFloat {
    let acceleration = abs(gravity) < 0.04 ? 0 : min(1, max(-1, gravity)) * 6
    let value = (speed + acceleration * dt) * exp(-3.5 * dt)
    return acceleration == 0 && abs(value) < 0.01 ? 0 : value
  }

  private func collide(_ position: inout CGFloat, speed: inout CGFloat, bounds: ClosedRange<CGFloat>) -> CGFloat {
    guard !bounds.contains(position) else { return 0 }
    let impact = position < bounds.lowerBound ? -speed : speed
    position = min(bounds.upperBound, max(bounds.lowerBound, position))
    if impact > 0 { speed = impact > 0.28 ? -speed * 0.16 : 0 }
    return impact
  }

  private mutating func separate() {
    for i in bodies.indices {
      for j in 0..<i {
        let dx = bodies[i].center.x - bodies[j].center.x
        let dy = bodies[i].center.y - bodies[j].center.y
        let distance = hypot(dx, dy)
        guard distance < 0.205 else { continue }
        let nx = distance == 0 ? 1 : dx / distance
        let ny = distance == 0 ? 0 : dy / distance
        let correction = (0.205 - distance) / 2
        let closing = (bodies[j].velocity.x - bodies[i].velocity.x) * nx
          + (bodies[j].velocity.y - bodies[i].velocity.y) * ny
        let impulse = max(0, closing) / 2
        for (index, sign) in [(i, 1.0), (j, -1.0)] {
          bodies[index].center.x += sign * nx * correction
          bodies[index].center.y += sign * ny * correction
          bodies[index].velocity.x += sign * nx * impulse
          bodies[index].velocity.y += sign * ny * impulse
        }
      }
    }
  }
}
