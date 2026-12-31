import SwiftUI

struct PhotoFlap: UIViewRepresentable {
  let faces: PhotoFaces
  let progress: CGFloat
  let blend: SIMD3<Double>?
  /// Edge of the canvas that the page turns toward.
  var edge: Edge = .bottom

  func makeUIView(context: Context) -> PageView { PageView() }

  func updateUIView(_ view: PageView, context: Context) {
    view.turn(toward: edge)
    view.show(faces, progress: progress, blend: blend)
  }

  final class PageView: UIView {
    private let top = CALayer()
    private let bottom = CALayer()
    private let hinge = CATransformLayer()
    private let front = CALayer()
    private let back = CALayer()
    private let cast = CAGradientLayer()
    private let crease = CAGradientLayer()
    private let page = CGRect(x: 0, y: 0, width: CANVAS_SIZE, height: CANVAS_SIZE / 2)
    private let fades = [CALayer(), CALayer(), CALayer()]
    private let rim = CAGradientLayer()
    private var shading = [CAGradientLayer]()
    private var edge = Edge.bottom

    init() {
      super.init(frame: .zero)
      isUserInteractionEnabled = false
      var perspective = CATransform3DIdentity
      perspective.m34 = -1 / 1580
      layer.sublayerTransform = perspective
      for part in [top, bottom, cast, crease, hinge] + fades { layer.addSublayer(part) }
      // Keep the pivot in front of the shadows when Core Animation sorts by depth.
      hinge.zPosition = 0.1
      let border = UIColor(white: 0.9, alpha: 0.9)
      for side in [front, back] {
        hinge.addSublayer(side)
        side.isDoubleSided = false
        side.masksToBounds = true
        side.cornerRadius = 38
        side.cornerCurve = .continuous
        side.borderColor = border.cgColor
        let shade = CAGradientLayer()
        shade.locations = [0, 0.2, 0.84, 1]
        let shades: [CGFloat] = side === front ? [0.06, 0.11, 0.21, 0.33] : [0.16, 0.07, 0.22, 0.18]
        shade.colors = shades.map { UIColor(white: side === front ? 0 : 1, alpha: $0).cgColor }
        side.addSublayer(shade)
        shading.append(shade)
      }
      let clear = border.withAlphaComponent(0).cgColor
      rim.colors = [clear, border.cgColor, border.cgColor, clear]
      let fade = 50 / Double(page.width - 2 * front.cornerRadius)
      rim.locations = [0, NSNumber(value: fade), NSNumber(value: 1 - fade), 1]
      hinge.addSublayer(rim)
      for fade in fades { fade.frame = CGRect(origin: .zero, size: CGSize(width: CANVAS_SIZE, height: CANVAS_SIZE)) }
      for shadow in [cast, crease] {
        shadow.colors = [0, 0.08, 0.27, 0.32, 0.13, 0].map { UIColor(white: 0, alpha: $0).cgColor }
      }
      cast.locations = [0, 0.23, 0.377, 0.49, 0.67, 1]
      crease.locations = [0, 0.29, 0.448, 0.459, 0.6, 1]
      layOut()
    }

    required init?(coder: NSCoder) { nil }

    func turn(toward edge: Edge) {
      guard edge != self.edge else { return }
      self.edge = edge
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      layOut()
      CATransaction.commit()
    }

    /// Place the layers for a page that turns down, turned to `edge`.
    private func layOut() {
      let unit = CGRect(x: 0, y: 0, width: 1, height: 1)
      func inUnit(_ x: CGFloat, _ y: CGFloat) -> CGPoint { turned(CGPoint(x: x, y: y), in: unit) }
      top.frame = turned(page)
      bottom.frame = turned(page.offsetBy(dx: 0, dy: page.height))
      hinge.transform = CATransform3DIdentity
      hinge.anchorPoint = inUnit(0.5, 1)
      hinge.frame = top.frame
      for layer in [front, back] {
        layer.transform = CATransform3DIdentity
        layer.frame = hinge.bounds
      }
      back.transform = rotation(.pi)
      front.maskedCorners = corners(at: edge.opposite)
      back.maskedCorners = corners(at: edge)
      for shade in shading { shade.frame = hinge.bounds }
      for gradient in shading + [cast, crease] {
        gradient.startPoint = inUnit(0.5, 0)
        gradient.endPoint = inUnit(0.5, 1)
      }
      rim.transform = CATransform3DIdentity
      let line = turned(CGRect(x: front.cornerRadius, y: -0.5, width: page.width - 2 * front.cornerRadius, height: 1))
      rim.frame = line.offsetBy(dx: -hinge.frame.minX, dy: -hinge.frame.minY)
      rim.startPoint = inUnit(0, 0.5)
      rim.endPoint = inUnit(1, 0.5)
      rim.transform = rotation(.pi / 2)
      for part in [front, top] { part.contentsRect = turned(CGRect(x: 0, y: 0, width: 1, height: 0.5), in: unit) }
      for part in [back, bottom] { part.contentsRect = turned(CGRect(x: 0, y: 0.5, width: 1, height: 0.5), in: unit) }
    }

    private func turned(_ point: CGPoint, in square: CGRect) -> CGPoint {
      let (x, y) = (point.x - square.midX, point.y - square.midY)
      return switch edge {
      case .bottom: point
      case .top: CGPoint(x: square.midX - x, y: square.midY - y)
      case .leading: CGPoint(x: square.midX - y, y: square.midY + x)
      case .trailing: CGPoint(x: square.midX + y, y: square.midY - x)
      }
    }

    private func turned(
      _ rect: CGRect, in square: CGRect = CGRect(x: 0, y: 0, width: CANVAS_SIZE, height: CANVAS_SIZE)
    ) -> CGRect {
      let start = turned(rect.origin, in: square)
      let end = turned(CGPoint(x: rect.maxX, y: rect.maxY), in: square)
      return CGRect(x: min(start.x, end.x), y: min(start.y, end.y),
                    width: abs(end.x - start.x), height: abs(end.y - start.y))
    }

    /// Return a rotation about the line in the middle of the canvas that the page turns over.
    private func rotation(_ angle: CGFloat) -> CATransform3D {
      switch edge {
      case .bottom: CATransform3DMakeRotation(angle, 1, 0, 0)
      case .top: CATransform3DMakeRotation(angle, -1, 0, 0)
      case .leading: CATransform3DMakeRotation(angle, 0, 1, 0)
      case .trailing: CATransform3DMakeRotation(angle, 0, -1, 0)
      }
    }

    private func corners(at edge: Edge) -> CACornerMask {
      switch edge {
      case .bottom: [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
      case .top: [.layerMinXMinYCorner, .layerMaxXMinYCorner]
      case .leading: [.layerMinXMinYCorner, .layerMinXMaxYCorner]
      case .trailing: [.layerMaxXMinYCorner, .layerMaxXMaxYCorner]
      }
    }

    func show(_ faces: PhotoFaces, progress: CGFloat, blend: SIMD3<Double>?) {
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      defer { CATransaction.commit() }
      let images = [faces.paper, faces.tracing, faces.kept]
      hinge.isHidden = blend != nil
      for fade in fades { fade.isHidden = blend == nil }
      if let blend {
        for (index, fade) in fades.enumerated() {
          fade.contents = images[index]
          let sum = (0...index).reduce(0.0) { $0 + blend[$1] }
          fade.opacity = sum == 0 ? 0 : Float(blend[index] / sum)
        }
        return
      }
      let previous = min(1, Int(progress))
      top.contents = images[previous + 1]
      bottom.contents = images[previous]
      front.contents = images[previous]
      back.contents = images[previous + 1]
      let angle = (progress - CGFloat(previous)) * .pi
      let depth = sin(angle)
      let middle = page.height
      let axis = cos(angle)
      let edge = middle - axis * middle / (1 - middle * depth / 1580)
      let center = edge + (3.5 - 7.5 * axis) * depth
      let radius = 7 + depth * 55
      cast.frame = turned(CGRect(x: 0, y: center - radius, width: page.width, height: radius * 2.65))
      crease.frame = turned(CGRect(x: 0, y: middle - 83 * depth, width: page.width, height: 181 * depth))
      for shadow in [cast, crease] { shadow.opacity = Float(min(1, depth * 1.4)) }
      hinge.transform = rotation(-angle)
      for side in [front, back] {
        side.borderWidth = depth * 1.4
        side.sublayers?.first?.opacity = Float(depth)
      }
    }
  }
}

private extension Edge {
  var opposite: Edge {
    switch self {
    case .top: .bottom
    case .bottom: .top
    case .leading: .trailing
    case .trailing: .leading
    }
  }
}
