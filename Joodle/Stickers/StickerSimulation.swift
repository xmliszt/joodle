import SwiftUI

struct StickerFootprint: Equatable {
  static let pouchAspect: CGFloat = 0.85
  static let width: CGFloat = 0.43
  static let seam: CGFloat = 0.112
  private let edges: [CGPoint]

  init(image: CGImage? = nil) {
    let side = 128
    guard let image, let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8,
      bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
      let pixels = context.data?.assumingMemoryBound(to: UInt8.self)
    else {
      edges = [CGPoint(x: -0.5, y: -0.5), CGPoint(x: 0.5, y: -0.5),
               CGPoint(x: -0.5, y: 0.5), CGPoint(x: 0.5, y: 0.5)]
      return
    }
    context.interpolationQuality = .high
    context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
    var points: [CGPoint] = []
    for y in 0..<side {
      let row = (y * side)..<((y + 1) * side)
      guard let left = row.first(where: { pixels[$0 * 4 + 3] > 0 }),
            let right = row.last(where: { pixels[$0 * 4 + 3] > 0 }) else { continue }
      for x in [left % side, right % side + 1] {
        points.append(CGPoint(x: CGFloat(x) / CGFloat(side) - 0.5, y: (CGFloat(y) + 0.5) / CGFloat(side) - 0.5))
      }
    }
    edges = points
  }

  func limits(angle: CGFloat) -> CGRect {
    let radians = angle * .pi / 180
    let c = cos(radians) * Self.width
    let s = sin(radians) * Self.width
    var left: CGFloat = 0, right: CGFloat = 0, top: CGFloat = 0, bottom: CGFloat = 0
    for point in edges {
      let x = point.x * c - point.y * s
      let y = (point.x * s + point.y * c) * Self.pouchAspect
      left = min(left, x)
      right = max(right, x)
      top = min(top, y)
      bottom = max(bottom, y)
    }
    let inset: CGFloat = 0.005
    let seal = Self.seam + 0.002
    return CGRect(x: inset - left, y: seal - top,
                  width: 1 - 2 * inset + left - right, height: 1 - inset - seal + top - bottom)
  }
}

struct StickerSimulation {
  struct Body: Equatable {
    var center: CGPoint
    var velocity = CGPoint.zero
    var angle: CGFloat
    var angularVelocity: CGFloat = 0
    let balance: CGFloat
    var footprint: StickerFootprint
    var limits: CGRect

    mutating func rotate(dt: CGFloat) {
      let speed = hypot(velocity.x, velocity.y)
      let turn = speed > 0.09 ? (velocity.x * 0.7 - velocity.y) * balance * 210 : 0
      angularVelocity = (angularVelocity + turn * dt) * exp(-6.5 * dt)
      if abs(angularVelocity) < 0.35 { angularVelocity = 0 }
      guard angularVelocity != 0 else { return }
      angle += angularVelocity * dt
      if abs(angle) > 15 {
        angle = min(15, max(-15, angle))
        angularVelocity *= -0.15
      }
      limits = footprint.limits(angle: angle)
    }
  }

  private let bounceThreshold: CGFloat = 0.28
  private(set) var bodies: [Body] = []
  private var cooldown: TimeInterval = 0
  private var stillTime: TimeInterval = 0
  private var stillStart: [Body] = []
  private var restingGravity: CGPoint?

  func isResting(gravity: CGPoint) -> Bool {
    guard let restingGravity else { return false }
    return hypot(gravity.x - restingGravity.x, gravity.y - restingGravity.y) < 0.02
  }

  mutating func resize(_ footprints: [StickerFootprint]) {
    let count = footprints.count
    guard bodies.map(\.footprint) != footprints else { return }
    restingGravity = nil
    stillTime = 0
    bodies = Array(bodies.prefix(count))
    for index in bodies.indices {
      bodies[index].footprint = footprints[index]
      bodies[index].limits = footprints[index].limits(angle: bodies[index].angle)
      _ = collideWithWalls(&bodies[index])
    }
    let pile = StickerPile(gravity: .zero)
    while bodies.count < count {
      let index = bodies.count
      let point = pile.center(index: index, count: count)
      let angle = (index.isMultiple(of: 2) ? -11.0 : 9.0) + CGFloat(index)
      let balance = (index.isMultiple(of: 2) ? 1.0 : -1.0) * (1 - CGFloat(index % 3) * 0.16)
      let offset = CGFloat(index / 2) * 0.024 * balance
      let footprint = footprints[index]
      var body = Body(center: CGPoint(x: point.x + offset, y: point.y), angle: angle, balance: balance,
                      footprint: footprint, limits: footprint.limits(angle: angle))
      _ = collideWithWalls(&body)
      bodies.append(body)
    }
  }

  mutating func advance(gravity: CGPoint, elapsed: TimeInterval) -> Bool {
    guard elapsed > 0, elapsed.isFinite, !isResting(gravity: gravity) else { return false }
    restingGravity = nil
    let duration = min(elapsed, 1 / 24)
    let steps = Int(ceil(duration * 120))
    let dt = duration / Double(steps)
    if stillTime == 0 { stillStart = bodies }
    cooldown -= duration
    var impact: CGFloat = 0
    for _ in 0..<steps {
      for index in bodies.indices {
        var body = bodies[index]
        let damping = exp(-(3.65 - body.balance * 0.65) * dt)
        body.velocity.x = velocity(body.velocity.x, gravity: gravity.x, dt: dt, damping: damping)
        body.velocity.y = velocity(body.velocity.y, gravity: gravity.y, dt: dt, damping: damping)
        body.center.x += body.velocity.x * dt
        body.center.y += body.velocity.y * dt
        bodies[index] = body
      }
      for _ in 0..<3 {
        separate()
        for index in bodies.indices {
          impact = max(impact, collideWithWalls(&bodies[index]))
        }
      }
      for index in bodies.indices {
        bodies[index].rotate(dt: dt)
        impact = max(impact, collideWithWalls(&bodies[index]))
      }
    }
    let still = zip(stillStart, bodies).allSatisfy { before, after in
      abs(after.angle - before.angle) < 0.2 &&
        hypot(after.center.x - before.center.x, after.center.y - before.center.y) < 0.0025
    }
    stillTime = still ? stillTime + duration : 0
    if stillTime > 0.2 {
      for index in bodies.indices {
        bodies[index].velocity = .zero
        bodies[index].angularVelocity = 0
      }
      restingGravity = gravity
      stillTime = 0
    }
    guard impact > 0.9, cooldown <= 0 else { return false }
    cooldown = 0.28
    return true
  }

  private func velocity(_ speed: CGFloat, gravity: CGFloat, dt: CGFloat, damping: CGFloat) -> CGFloat {
    let acceleration = abs(gravity) < 0.04 ? 0 : min(1, max(-1, gravity)) * 6
    let value = (speed + acceleration * dt) * damping
    return acceleration == 0 && abs(value) < 0.01 ? 0 : value
  }

  private func collideWithWalls(_ body: inout Body) -> CGFloat {
    let x = collide(&body.center.x, speed: &body.velocity.x, bounds: body.limits.minX...body.limits.maxX)
    let y = collide(&body.center.y, speed: &body.velocity.y, bounds: body.limits.minY...body.limits.maxY)
    if x > bounceThreshold {
      let side: CGFloat = body.center.x < 0.5 ? -1 : 1
      body.angularVelocity -= side * (x * body.balance * 38 + body.velocity.y * 65)
      body.velocity.y *= 0.85
    }
    if y > bounceThreshold {
      let side: CGFloat = body.center.y < 0.5 ? -1 : 1
      body.angularVelocity += side * (body.velocity.x * 65 + y * body.balance * 38)
      body.velocity.x *= 0.85
    }
    return max(x, y)
  }

  private func collide(_ position: inout CGFloat, speed: inout CGFloat, bounds: ClosedRange<CGFloat>) -> CGFloat {
    guard !bounds.contains(position) else { return 0 }
    let impact = position < bounds.lowerBound ? -speed : speed
    position = min(bounds.upperBound, max(bounds.lowerBound, position))
    if impact > 0 { speed = impact > bounceThreshold ? -speed * 0.16 : 0 }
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
        let impulse = max(0, closing) * (closing > bounceThreshold ? 0.59 : 0.5)
        let slip = (bodies[i].velocity.y - bodies[j].velocity.y) * nx
          - (bodies[i].velocity.x - bodies[j].velocity.x) * ny
        let friction = min(impulse * 0.3, max(-impulse * 0.3, slip * 0.12))
        for (index, sign) in [(i, 1.0), (j, -1.0)] {
          bodies[index].center.x += sign * nx * correction
          bodies[index].center.y += sign * ny * correction
          bodies[index].velocity.x += sign * (nx * impulse + ny * friction)
          bodies[index].velocity.y += sign * (ny * impulse - nx * friction)
          if closing > bounceThreshold {
            bodies[index].angularVelocity += friction * 300 + sign * impulse * bodies[index].balance * 35
          }
        }
      }
    }
  }
}
