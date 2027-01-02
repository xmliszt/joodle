import SwiftUI

struct BackdropDrag {
  private let start: PhotoPosition
  private let midpoint: CGPoint
  private var previous: Double
  private var sweep = 0.0
  private var threshold: Double?

  init(start: PhotoPosition, midpoint: CGPoint, angle: Double) {
    self.start = start
    self.midpoint = midpoint
    previous = angle
  }

  mutating func position(midpoint: CGPoint, angle: Double) -> PhotoPosition {
    sweep += (angle - previous).remainder(dividingBy: 2 * .pi)
    previous = angle
    let tolerance = 8 * Double.pi / 180
    if threshold == nil, abs(sweep) > tolerance {
      threshold = copysign(tolerance, sweep)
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
