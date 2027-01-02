import SwiftUI

struct BackdropDrag {
  static let tolerance = 8 * Double.pi / 180

  struct Contact {
    let midpoint: CGPoint
    let angle: Double
    let distance: CGFloat

    func pinched(to distance: CGFloat) -> Bool {
      abs(self.distance - distance) >= 10
    }

    func twisted(to angle: Double) -> Bool {
      abs((angle - self.angle).remainder(dividingBy: 2 * .pi)) > tolerance
    }

    func begins(at next: Contact) -> Bool {
      hypot(next.midpoint.x - midpoint.x, next.midpoint.y - midpoint.y) >= 10
        || twisted(to: next.angle) || pinched(to: next.distance)
    }
  }

  private let start: PhotoPosition
  private let midpoint: CGPoint
  private let contact: Contact
  private var pinchStart: CGFloat?
  private var previous: Double
  private var sweep = 0.0
  private var threshold: Double?

  init(start: PhotoPosition, midpoint: CGPoint, contact: Contact, current: Contact) {
    self.start = start
    self.midpoint = midpoint
    self.contact = contact
    pinchStart = contact.pinched(to: current.distance) ? current.distance : nil
    let turning = contact.twisted(to: current.angle)
    previous = turning ? current.angle : contact.angle
    threshold = turning ? 0 : nil
  }

  mutating func position(midpoint: CGPoint, current: Contact) -> PhotoPosition {
    if pinchStart == nil, contact.pinched(to: current.distance) {
      pinchStart = current.distance
    }
    let range = CameraReferenceContext.photoZoomRange
    let zoom = pinchStart.map {
      min(max(start.zoom * (current.distance / max(1, $0)), range.lowerBound), range.upperBound)
    } ?? start.zoom
    sweep += (current.angle - previous).remainder(dividingBy: 2 * .pi)
    previous = current.angle
    if threshold == nil, abs(sweep) > Self.tolerance {
      threshold = copysign(Self.tolerance, sweep)
    }
    let turn = sweep - (threshold ?? sweep)
    let rotation = Angle.radians(start.rotation.radians + turn)
    let scale = PhotoBackdropGeometry.effectiveZoom(zoom: zoom, rotation: rotation)
      / PhotoBackdropGeometry.effectiveZoom(zoom: start.zoom, rotation: start.rotation)
    let center = CANVAS_SIZE / 2
    let delta = CGPoint(x: start.offset.width - (self.midpoint.x - center),
                        y: start.offset.height - (self.midpoint.y - center))
      .applying(CGAffineTransform(rotationAngle: turn))
    return PhotoPosition(zoom: zoom, rotation: rotation, offset: CGSize(
      width: midpoint.x - center + scale * delta.x, height: midpoint.y - center + scale * delta.y))
  }
}
