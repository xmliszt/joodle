import SwiftUI

struct StickerFootprint: Equatable {
  static let pouchAspect: CGFloat = 0.85
  static func width(count: Int, defaultWidth: CGFloat = 0.43) -> CGFloat {
    count <= 4 ? defaultWidth : count <= 12 ? 0.29 : 0.25
  }

  var width = Self.width(count: 1)
  static let seam: CGFloat = 0.112
  private static let maskSide = 128
  private let mask: [UInt64]
  private let edges: [CGPoint]

  let acceleration: CGFloat

  init(image: CGImage? = nil, strokeCount: Int? = nil) {
    let exact = strokeCount.flatMap { count -> CGFloat? in
      guard count > 0 else { return nil }
      let extra = CGFloat(min(count, 81) - 1)
      return 3.6 + 6 * extra / (extra + 10)
    }
    let side = Self.maskSide
    let words = side * side / UInt64.bitWidth
    guard let image, let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8,
      bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
      let pixels = context.data?.assumingMemoryBound(to: UInt8.self)
    else {
      acceleration = exact ?? 6
      mask = Array(repeating: .max, count: words)
      edges = [CGPoint(x: -0.5, y: -0.5), CGPoint(x: 0.5, y: -0.5),
               CGPoint(x: -0.5, y: 0.5), CGPoint(x: 0.5, y: 0.5)]
      return
    }
    context.interpolationQuality = .high
    context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
    var ink = [UInt64](repeating: 0, count: words)
    var points: [CGPoint] = []
    var runs = 0
    for y in 0..<side {
      let row = (y * side)..<((y + 1) * side)
      guard let left = row.first(where: { pixels[$0 * 4 + 3] > 0 }),
            let right = row.last(where: { pixels[$0 * 4 + 3] > 0 }) else { continue }
      for pixel in left...right where pixels[pixel * 4 + 3] > 0 {
        if exact == nil {
          if pixel == left || pixels[(pixel - 1) * 4 + 3] == 0 { runs += 1 }
          if y == 0 || pixels[(pixel - side) * 4 + 3] == 0 { runs += 1 }
        }
        ink[pixel / UInt64.bitWidth] |= 1 << (pixel % UInt64.bitWidth)
      }
      for x in [left % side, right % side + 1] {
        points.append(CGPoint(x: CGFloat(x) / CGFloat(side) - 0.5, y: (CGFloat(y) + 0.5) / CGFloat(side) - 0.5))
      }
    }
    acceleration = exact ?? (4.8 + min(2.4, CGFloat(runs) / CGFloat(side) * 0.7))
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
    var left = CGPoint(x: CGFloat.infinity, y: 0)
    var right = CGPoint(x: -CGFloat.infinity, y: 0)
    var top = CGPoint(x: 0, y: CGFloat.infinity)
    var bottom = CGPoint(x: 0, y: -CGFloat.infinity)
    var low: CGPoint { CGPoint(x: left.x, y: top.y) }
    var high: CGPoint { CGPoint(x: right.x, y: bottom.y) }

    var limits: CGRect {
      let inset: CGFloat = 0.005
      let seal = StickerFootprint.seam + 0.002
      return CGRect(x: inset - low.x, y: seal - low.y,
                    width: 1 - 2 * inset + low.x - high.x, height: 1 - inset - seal + low.y - high.y)
    }

    mutating func include(_ point: CGPoint) {
      if point.x < left.x { left = point }
      if point.x > right.x { right = point }
      if point.y < top.y { top = point }
      if point.y > bottom.y { bottom = point }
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
  struct Body: Identifiable, Equatable {
    let id: UUID
    var center: CGPoint
    var velocity = CGPoint.zero
    var angle: CGFloat
    var angularVelocity: CGFloat = 0
    let balance: CGFloat
    var footprint: StickerFootprint
    var bounds: StickerFootprint.Bounds
    var sampleRegion: CGRect?

    var limits: CGRect {
      guard let sampleRegion else { return bounds.limits }
      return bounds.limits.intersection(sampleRegion)
    }

    func isSupported(under tilt: CGPoint) -> Bool {
      let walls = limits
      return (tilt.x == 0 || center.x == (tilt.x < 0 ? walls.minX : walls.maxX)) &&
        (tilt.y == 0 || center.y == (tilt.y < 0 ? walls.minY : walls.maxY))
    }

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
  private(set) var canSound = false
  private var cooldown: TimeInterval = 0
  private var stillTime: TimeInterval = 0
  private var stillStart: [Body] = []
  private var restingGravity: CGPoint?

  func isResting(gravity: CGPoint) -> Bool {
    guard let restingGravity else { return false }
    func remainsSupported(_ value: CGFloat, resting: CGFloat) -> Bool {
      let tilt = filtered(value)
      return tilt == 0 || tilt * filtered(resting) > 0
    }
    return hypot(gravity.x - restingGravity.x, gravity.y - restingGravity.y) < 0.02 &&
      remainsSupported(gravity.x, resting: restingGravity.x) &&
      remainsSupported(gravity.y, resting: restingGravity.y)
  }

  static let deposit = CGPoint(x: 0.5, y: 0.4)
  static let depositAngle: CGFloat = -6

  mutating func resize(_ pieces: [(id: UUID, footprint: StickerFootprint)],
                       width: CGFloat? = nil, dropping: UUID? = nil, reduceMotion: Bool = false) {
    let count = pieces.count
    let sized = pieces.map { piece in
      var footprint = piece.footprint
      footprint.width = width ?? StickerFootprint.width(count: count, defaultWidth: footprint.width)
      return (id: piece.id, footprint: footprint)
    }
    if bodies.elementsEqual(sized, by: { $0.id == $1.id && $0.footprint == $1.footprint }) { return }
    canSound = dropping != nil
    grip = nil
    let settled = !reduceMotion && restingGravity != nil
    wake()
    let existing = Dictionary(uniqueKeysWithValues: bodies.map { ($0.id, $0) })
    let drift: CGFloat = (bodies.first?.center.x ?? 0.5) > 0.5 ? -0.45 : 0.45
    let pile = StickerPile(gravity: .zero)
    bodies = sized.enumerated().map { index, piece in
      let footprint = piece.footprint
      if var body = existing[piece.id] {
        if body.footprint != footprint {
          let walls = body.limits
          body.footprint = footprint
          body.bounds = footprint.bounds(angle: body.angle)
          if settled {
            if body.center.x == walls.minX { body.center.x = body.limits.minX }
            if body.center.x == walls.maxX { body.center.x = body.limits.maxX }
            if body.center.y == walls.minY { body.center.y = body.limits.minY }
            if body.center.y == walls.maxY { body.center.y = body.limits.maxY }
          }
          _ = collideWithWalls(&body)
        }
        return body
      }
      let point = pile.center(index: index, count: count)
      let incoming = piece.id == dropping && !reduceMotion
      let center = incoming ? Self.deposit : CGPoint(x: point.x, y: point.y)
      let angle = incoming ? Self.depositAngle : (index.isMultiple(of: 2) ? -11.0 : 9.0) + CGFloat(index % 7)
      let balance = (index.isMultiple(of: 2) ? 1.0 : -1.0) * (1 - CGFloat(index % 3) * 0.16)
      var body = Body(id: piece.id, center: center, angle: angle, balance: balance,
                      footprint: footprint, bounds: footprint.bounds(angle: angle))
      if incoming {
        body.velocity = CGPoint(x: drift, y: 0.9)
      }
      _ = collideWithWalls(&body)
      return body
    }
    guard reduceMotion, dropping != nil || !existing.isEmpty else { return }
    var residents = bodies.compactMap { existing[$0.id] == nil ? nil : $0.center }
    for index in bodies.indices where existing[bodies[index].id] == nil {
      let center = pile.availableCenter(count: count, limits: bodies[index].limits, residents: residents)
      bodies[index].center = center
      residents.append(center)
    }
  }

  mutating func arrangeSamples(settled: Bool) {
    wake()
    let full = bodies.count > StickerPages.capacity
    let columns = full ? 4 : 3
    for index in bodies.indices {
      var body = bodies[index]
      let row = index / columns
      let column = index % columns
      let variation = CGFloat(index * 3 % 7) / 6
      let stagger: CGFloat = row.isMultiple(of: 2) ? -0.019 : 0.019
      let x = 0.5 + (CGFloat(column) - CGFloat(columns - 1) / 2) * (full ? 0.21 : 0.26) + stagger
      let floor = 0.88 - CGFloat(row) * (full ? 0.13 : 0.16) - variation * 0.045
      let travel: CGFloat = full ? 0.16 : 0.24
      body.sampleRegion = CGRect(x: x - travel, y: 0, width: 2 * travel, height: floor)
      let y = settled ? body.limits.maxY : min(body.limits.maxY, body.limits.minY + variation * 0.09)
      body.center = CGPoint(x: x, y: y)
      body.velocity = settled ? .zero : CGPoint(x: (variation - 0.5) * 0.18, y: 0.55 + variation)
      bodies[index] = body
    }
  }

  mutating func supportSamples() {
    let travel: CGFloat = bodies.count > StickerPages.capacity ? 0.15 : 0.48
    for index in bodies.indices {
      guard var region = bodies[index].sampleRegion else { continue }
      region.origin.y = region.maxY - travel
      region.size.height = travel
      bodies[index].sampleRegion = region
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
    canSound = true
    bodies[grip.index].velocity = .zero
    bodies[grip.index].angularVelocity = 0
    wake()
  }

  mutating func drag(to point: CGPoint) {
    guard let grip else { return }
    let index = grip.index
    let limits = bodies[index].limits
    let x = min(limits.maxX, max(limits.minX, point.x - grip.offset.x))
    let y = min(limits.maxY, max(limits.minY, point.y - grip.offset.y))
    bodies[index].center = CGPoint(x: x, y: y)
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
    if restingGravity != nil { canSound = true }
    restingGravity = nil
    let duration = min(elapsed, 1 / 24)
    let steps = Int(ceil(duration * 120))
    let dt = duration / Double(steps)
    if stillTime == 0 { stillStart = bodies }
    cooldown -= duration
    let damping = exp(-3.3 * dt)
    let tilt = CGPoint(x: filtered(gravity.x), y: filtered(gravity.y))
    var impact: CGFloat = 0
    for _ in 0..<steps {
      for index in bodies.indices where index != grip?.index {
        var body = bodies[index]
        let impulse = body.footprint.acceleration * dt
        body.velocity.x = velocity(body.velocity.x, impulse: tilt.x * impulse, damping: damping)
        body.velocity.y = velocity(body.velocity.y, impulse: tilt.y * impulse, damping: damping)
        body.center.x += body.velocity.x * dt
        body.center.y += body.velocity.y * dt
        impact = max(impact, collideWithWalls(&body))
        body.rotate(dt: dt)
        impact = max(impact, collideWithWalls(&body))
        bodies[index] = body
      }
    }
    let still = grip == nil && zip(stillStart, bodies).allSatisfy { before, after in
      after.isSupported(under: tilt) &&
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

  private func filtered(_ gravity: CGFloat) -> CGFloat {
    guard gravity.isFinite else { return 0 }
    let magnitude = min(1, max(0, (abs(gravity) - 0.04) / 0.96))
    return gravity < 0 ? -magnitude : magnitude
  }

  private func velocity(_ speed: CGFloat, impulse: CGFloat, damping: CGFloat) -> CGFloat {
    let value = (speed + impulse) * damping
    return impulse == 0 && abs(value) < 0.01 ? 0 : value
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
}
