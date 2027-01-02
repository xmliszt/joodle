import SwiftUI

struct BackdropDrag {
  static let tolerance = 8 * Double.pi / 180

  struct Contact {
    let midpoint: CGPoint
    let angle: Double

    func twisted(to angle: Double) -> Bool {
      abs((angle - self.angle).remainder(dividingBy: 2 * .pi)) > tolerance
    }

    func begins(at point: CGPoint, angle: Double) -> Bool {
      hypot(point.x - midpoint.x, point.y - midpoint.y) >= 10
        || twisted(to: angle)
    }
  }

  private let start: PhotoPosition
  private let midpoint: CGPoint
  private var previous: Double
  private var sweep = 0.0
  private var threshold: Double?

  init(start: PhotoPosition, midpoint: CGPoint, angle: Double, contact: Contact) {
    self.start = start
    self.midpoint = midpoint
    let turning = contact.twisted(to: angle)
    previous = turning ? angle : contact.angle
    threshold = turning ? 0 : nil
  }

  mutating func position(midpoint: CGPoint, angle: Double) -> PhotoPosition {
    sweep += (angle - previous).remainder(dividingBy: 2 * .pi)
    previous = angle
    if threshold == nil, abs(sweep) > Self.tolerance {
      threshold = copysign(Self.tolerance, sweep)
    }
    let turn = sweep - (threshold ?? sweep)
    let rotation = Angle.radians(start.rotation.radians + turn)
    let scale = PhotoBackdropGeometry.effectiveZoom(zoom: start.zoom, rotation: rotation)
      / PhotoBackdropGeometry.effectiveZoom(zoom: start.zoom, rotation: start.rotation)
    let center = CANVAS_SIZE / 2
    let delta = CGPoint(x: start.offset.width - (self.midpoint.x - center),
                        y: start.offset.height - (self.midpoint.y - center))
      .applying(CGAffineTransform(rotationAngle: turn))
    return PhotoPosition(zoom: start.zoom, rotation: rotation, offset: CGSize(
      width: midpoint.x - center + scale * delta.x, height: midpoint.y - center + scale * delta.y))
  }
}
