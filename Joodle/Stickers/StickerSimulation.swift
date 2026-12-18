import SwiftUI

struct StickerFootprint: Equatable {
  static let pouchAspect: CGFloat = 0.85
  var width: CGFloat = 0.43
  static let seam: CGFloat = 0.112
  private static let maskSide = 128
  private let mask: [UInt64]
  private let edges: [CGPoint]

  init(image: CGImage? = nil) {
    let side = Self.maskSide
    let words = side * side / UInt64.bitWidth
    guard let image, let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8,
      bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
      let pixels = context.data?.assumingMemoryBound(to: UInt8.self)
    else {
      mask = Array(repeating: .max, count: words)
      edges = [CGPoint(x: -0.5, y: -0.5), CGPoint(x: 0.5, y: -0.5),
               CGPoint(x: -0.5, y: 0.5), CGPoint(x: 0.5, y: 0.5)]
      return
    }
    context.interpolationQuality = .high
    context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
    var ink = [UInt64](repeating: 0, count: words)
    var points: [CGPoint] = []
    for y in 0..<side {
      let row = (y * side)..<((y + 1) * side)
      guard let left = row.first(where: { pixels[$0 * 4 + 3] > 0 }),
            let right = row.last(where: { pixels[$0 * 4 + 3] > 0 }) else { continue }
      for pixel in left...right where pixels[pixel * 4 + 3] > 0 {
        ink[pixel / UInt64.bitWidth] |= 1 << (pixel % UInt64.bitWidth)
      }
      for x in [left % side, right % side + 1] {
        points.append(CGPoint(x: CGFloat(x) / CGFloat(side) - 0.5, y: (CGFloat(y) + 0.5) / CGFloat(side) - 0.5))
      }
    }
    mask = ink
    edges = points
  }

  private func maskPoint(at offset: CGPoint, angle: CGFloat) -> CGPoint {
    let radians = -angle * .pi / 180
    let x = offset.x / width
    let y = offset.y / (width * Self.pouchAspect)
    let u = x * cos(radians) - y * sin(radians) + 0.5
    let v = x * sin(radians) + y * cos(radians) + 0.5
    return CGPoint(x: u * CGFloat(Self.maskSide), y: v * CGFloat(Self.maskSide))
  }

  func containsInk(at offset: CGPoint, angle: CGFloat) -> Bool {
    let point = maskPoint(at: offset, angle: angle)
    let side = Self.maskSide
    guard (0..<CGFloat(side)).contains(point.x), (0..<CGFloat(side)).contains(point.y) else { return false }
    let pixel = Int(point.y) * side + Int(point.x)
    return mask[pixel / UInt64.bitWidth] & (1 << (pixel % UInt64.bitWidth)) != 0
  }

  func expandedTarget(center: CGPoint, bounds: Bounds, size: CGSize) -> CGRect? {
    let target: CGFloat = 44
    let low = bounds.low
    let high = bounds.high
    guard !edges.isEmpty, (high.x - low.x) * size.width < target, (high.y - low.y) * size.height < target else { return nil }
    let x = (center.x + (low.x + high.x) / 2) * size.width
    let y = (center.y + (low.y + high.y) / 2) * size.height
    return CGRect(x: max(0, min(x - target / 2, size.width - target)),
                  y: max(0, min(y - target / 2, size.height - target)),
                  width: min(target, size.width), height: min(target, size.height))
  }

  func inkDistance(at offset: CGPoint, angle: CGFloat, size: CGSize) -> CGFloat {
    let point = maskPoint(at: offset, angle: angle)
    var nearestSquared = CGFloat.infinity
    for (index, word) in mask.enumerated() where word != 0 {
      var remaining = word
      while remaining != 0 {
        let pixel = index * UInt64.bitWidth + remaining.trailingZeroBitCount
        let dx = max(0, abs(point.x - CGFloat(pixel % Self.maskSide) - 0.5) - 0.5)
        let dy = max(0, abs(point.y - CGFloat(pixel / Self.maskSide) - 0.5) - 0.5)
        nearestSquared = min(nearestSquared, dx * dx + dy * dy)
        remaining &= remaining - 1
      }
    }
    return sqrt(nearestSquared) * width * size.width / CGFloat(Self.maskSide)
  }

  struct Bounds: Equatable {
    static let axes = [CGPoint(x: 1, y: 0), CGPoint(x: 0, y: 1),
                       CGPoint(x: 1, y: 1), CGPoint(x: 1, y: -1)]
    var low = SIMD4<Double>(repeating: .infinity)
    var high = SIMD4<Double>(repeating: -.infinity)
    var left = CGPoint.zero
    var right = CGPoint.zero
    var top = CGPoint.zero
    var bottom = CGPoint.zero

    var limits: CGRect {
      let inset: CGFloat = 0.005
      let seal = StickerFootprint.seam + 0.002
      return CGRect(x: inset - low.x, y: seal - low.y,
                    width: 1 - 2 * inset + low.x - high.x, height: 1 - inset - seal + low.y - high.y)
    }

    mutating func include(_ point: CGPoint) {
      if point.x < low.x { left = point }
      if point.x > high.x { right = point }
      if point.y < low.y { top = point }
      if point.y > high.y { bottom = point }
      let projection = SIMD4<Double>(point.x, point.y, point.x + point.y, point.x - point.y)
      low = pointwiseMin(low, projection)
      high = pointwiseMax(high, projection)
    }
  }

  func bounds(angle: CGFloat) -> Bounds {
    let radians = angle * .pi / 180
    let c = cos(radians) * width
    let s = sin(radians) * width
    var bounds = Bounds()
    for point in edges {
      bounds.include(CGPoint(x: point.x * c - point.y * s, y: (point.x * s + point.y * c) * Self.pouchAspect))
    }
    if edges.isEmpty { bounds.include(.zero) }
    return bounds
  }

  func limits(angle: CGFloat) -> CGRect { bounds(angle: angle).limits }
}

struct StickerSimulation {
  struct Body: Equatable {
    var center: CGPoint
    var velocity = CGPoint.zero
    var angle: CGFloat
    var angularVelocity: CGFloat = 0
    let balance: CGFloat
    var footprint: StickerFootprint
    var bounds: StickerFootprint.Bounds
    var limits: CGRect { bounds.limits }

    mutating func spin(_ change: CGFloat) {
      angularVelocity = min(360, max(-360, angularVelocity + change))
    }

    mutating func rotate(dt: CGFloat) {
      let speed = hypot(velocity.x, velocity.y)
      let turn = speed > 0.28 ? (velocity.x * 0.7 - velocity.y) * balance * 520 : 0
      angularVelocity = (angularVelocity + turn * dt) * exp(-5 * dt)
      if abs(angularVelocity) < 0.35 { angularVelocity = 0 }
      guard angularVelocity != 0 else { return }
      angle += angularVelocity * dt
      if abs(angle) > 48 {
        angle = min(48, max(-48, angle))
        angularVelocity *= -0.15
      }
      bounds = footprint.bounds(angle: angle)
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
    let footprints = footprints.map { piece in
      var footprint = piece
      if count > 4 { footprint.width = 0.29 }
      return footprint
    }
    guard bodies.map(\.footprint) != footprints else { return }
    grip = nil
    wake()
    bodies = Array(bodies.prefix(count))
    for index in bodies.indices {
      bodies[index].footprint = footprints[index]
      bodies[index].bounds = footprints[index].bounds(angle: bodies[index].angle)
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
                      footprint: footprint, bounds: footprint.bounds(angle: angle))
      _ = collideWithWalls(&body)
      bodies.append(body)
    }
  }

  private struct Grip {
    let index: Int
    let offset: CGPoint
  }

  private var grip: Grip?

  private mutating func wake() {
    restingGravity = nil
    stillTime = 0
  }

  mutating func grab(at point: CGPoint, size: CGSize) {
    guard grip == nil else { return }
    let finger = CGPoint(x: point.x * size.width, y: point.y * size.height)
    var nearest = CGFloat.infinity
    for (index, body) in bodies.enumerated() {
      let offset = CGPoint(x: point.x - body.center.x, y: point.y - body.center.y)
      if body.footprint.containsInk(at: offset, angle: body.angle) {
        grip = Grip(index: index, offset: offset)
        break
      }
      guard let target = body.footprint.expandedTarget(center: body.center, bounds: body.bounds, size: size),
            target.contains(finger) else { continue }
      let distance = body.footprint.inkDistance(at: offset, angle: body.angle, size: size)
      if distance < nearest {
        grip = Grip(index: index, offset: offset)
        nearest = distance
      }
    }
    guard let grip else { return }
    bodies[grip.index].velocity = .zero
    bodies[grip.index].angularVelocity = 0
    wake()
  }

  mutating func drag(to point: CGPoint, velocity: CGPoint, moving: Bool) -> Bool {
    guard let grip else { return false }
    let index = grip.index
    let limits = bodies[index].limits
    let origin = bodies[index].center
    let x = min(limits.maxX, max(limits.minX, point.x - grip.offset.x))
    let y = min(limits.maxY, max(limits.minY, point.y - grip.offset.y))
    let steps = max(1, Int(ceil(hypot(x - origin.x, y - origin.y) / 0.04)))
    bodies[index].velocity = moving ? bounded(velocity) : .zero
    var impact: CGFloat = 0
    for step in 1..<steps {
      let t = CGFloat(step) / CGFloat(steps)
      bodies[index].center = CGPoint(x: origin.x + (x - origin.x) * t, y: origin.y + (y - origin.y) * t)
      impact = max(impact, resolveContacts())
    }
    bodies[index].center = CGPoint(x: x, y: y)
    impact = max(impact, resolveContacts())
    bodies[index].velocity = .zero
    return feedback(impact)
  }

  mutating func release(velocity: CGPoint = .zero) {
    guard let grip else { return }
    self.grip = nil
    wake()
    let speed = bounded(velocity)
    bodies[grip.index].velocity = speed
    bodies[grip.index].spin((grip.offset.x * speed.y - grip.offset.y * speed.x) * 780)
  }

  private func bounded(_ velocity: CGPoint) -> CGPoint {
    let speed = hypot(velocity.x, velocity.y)
    guard speed.isFinite, speed > 0.12 else { return .zero }
    let scale = min(1, 3 / speed)
    return CGPoint(x: velocity.x * scale, y: velocity.y * scale)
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
      for index in bodies.indices where index != grip?.index {
        var body = bodies[index]
        let damping = exp(-(3.65 - body.balance * 0.65) * dt)
        body.velocity.x = velocity(body.velocity.x, gravity: gravity.x, dt: dt, damping: damping)
        body.velocity.y = velocity(body.velocity.y, gravity: gravity.y, dt: dt, damping: damping)
        body.center.x += body.velocity.x * dt
        body.center.y += body.velocity.y * dt
        bodies[index] = body
      }
      impact = max(impact, resolveContacts())
      for index in bodies.indices where index != grip?.index {
        bodies[index].rotate(dt: dt)
        impact = max(impact, collideWithWalls(&bodies[index]))
      }
    }
    let still = grip == nil && zip(stillStart, bodies).allSatisfy { before, after in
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
    return feedback(impact)
  }

  private mutating func feedback(_ impact: CGFloat) -> Bool {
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
      let arm = side < 0 ? body.bounds.left.y : body.bounds.right.y
      body.spin(side * (x * arm * 530 - body.velocity.y * 90) - body.angularVelocity * 1.25)
      body.velocity.y *= 0.85
    }
    if y > bounceThreshold {
      let side: CGFloat = body.center.y < 0.5 ? -1 : 1
      let arm = side < 0 ? body.bounds.top.x : body.bounds.bottom.x
      body.spin(side * (body.velocity.x * 90 - y * arm * 530) - body.angularVelocity * 1.25)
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

  private mutating func resolveContacts() -> CGFloat {
    var impact: CGFloat = 0
    for _ in 0..<3 {
      for i in bodies.indices {
        for j in 0..<i {
          impact = max(impact, separate(i, j))
        }
      }
      for index in bodies.indices where index != grip?.index {
        impact = max(impact, collideWithWalls(&bodies[index]))
      }
    }
    return impact
  }

  private mutating func separate(_ i: Int, _ j: Int) -> CGFloat {
    let a = bodies[i]
    let b = bodies[j]
    let dx = a.center.x - b.center.x
    let dy = a.center.y - b.center.y
    var depth = CGFloat.infinity
    var normal = CGPoint.zero
    for (index, axis) in StickerFootprint.Bounds.axes.enumerated() {
      let distance = dx * axis.x + dy * axis.y
      let positive = b.bounds.high[index] - a.bounds.low[index] - distance
      let negative = a.bounds.high[index] - b.bounds.low[index] + distance
      guard positive > 0, negative > 0 else { return 0 }
      let scale: CGFloat = index < 2 ? 1 : 1 / sqrt(2)
      let overlap = min(positive, negative) * scale
      if overlap < depth {
        depth = overlap
        let sign = positive < negative ? scale : -scale
        normal = CGPoint(x: axis.x * sign, y: axis.y * sign)
      }
    }
    let distance = max(hypot(dx, dy), 0.001)
    let x = normal.x + 0.4 * dx / distance
    let y = normal.y + 0.4 * dy / distance
    let length = hypot(x, y)
    let nx = x / length
    let ny = y / length
    let closing = (b.velocity.x - a.velocity.x) * nx + (b.velocity.y - a.velocity.y) * ny
    let share: CGFloat = grip?.index == i || grip?.index == j ? 1 : 0.5
    let impulse = max(0, closing) * share * (closing > bounceThreshold ? 1.18 : 1)
    let slip = (a.velocity.y - b.velocity.y) * nx - (a.velocity.x - b.velocity.x) * ny
    let friction = min(impulse * 0.3, max(-impulse * 0.3, slip * 0.12))
    let arm = (dy * nx - dx * ny) / 2
    for (index, sign) in [(i, 1.0), (j, -1.0)] where index != grip?.index {
      bodies[index].center.x += sign * nx * depth * share
      bodies[index].center.y += sign * ny * depth * share
      bodies[index].velocity.x += sign * (nx * impulse + ny * friction)
      bodies[index].velocity.y += sign * (ny * impulse - nx * friction)
      if closing > bounceThreshold {
        bodies[index].spin(friction * 360 + impulse * arm * 850)
      }
    }
    return closing
  }
}
