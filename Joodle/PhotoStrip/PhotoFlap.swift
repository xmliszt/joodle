import SwiftUI

struct PhotoFlap: UIViewRepresentable {
  let faces: PhotoFaces
  let progress: CGFloat
  let blend: SIMD3<Double>?

  func makeUIView(context: Context) -> PageView { PageView() }

  func updateUIView(_ view: PageView, context: Context) {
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

    init() {
      super.init(frame: .zero)
      isUserInteractionEnabled = false
      var perspective = CATransform3DIdentity
      perspective.m34 = -1 / 1580
      layer.sublayerTransform = perspective
      for part in [top, bottom, cast, crease, hinge] + fades { layer.addSublayer(part) }
      top.frame = page
      bottom.frame = page.offsetBy(dx: 0, dy: page.height)
      hinge.anchorPoint = CGPoint(x: 0.5, y: 1)
      hinge.frame = page
      // Keep the pivot in front of the shadows when Core Animation sorts by depth.
      hinge.zPosition = 0.1
      let border = UIColor(white: 0.9, alpha: 0.9)
      for side in [front, back] {
        hinge.addSublayer(side)
        side.frame = page
        side.isDoubleSided = false
        side.masksToBounds = true
        side.cornerRadius = 38
        side.cornerCurve = .continuous
        side.borderColor = border.cgColor
        let shade = CAGradientLayer()
        shade.frame = page
        shade.locations = [0, 0.2, 0.84, 1]
        let shades: [CGFloat] = side === front ? [0.06, 0.11, 0.21, 0.33] : [0.16, 0.07, 0.22, 0.18]
        shade.colors = shades.map { UIColor(white: side === front ? 0 : 1, alpha: $0).cgColor }
        side.addSublayer(shade)
      }
      front.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
      back.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
      let edge = CAGradientLayer()
      edge.bounds = CGRect(x: 0, y: 0, width: page.width - 2 * front.cornerRadius, height: 1)
      edge.position = CGPoint(x: page.midX, y: page.minY)
      edge.startPoint = CGPoint(x: 0, y: 0.5)
      edge.endPoint = CGPoint(x: 1, y: 0.5)
      let clear = border.withAlphaComponent(0).cgColor
      edge.colors = [clear, border.cgColor, border.cgColor, clear]
      let fade = 50 / Double(edge.bounds.width)
      edge.locations = [0, NSNumber(value: fade), NSNumber(value: 1 - fade), 1]
      edge.transform = CATransform3DMakeRotation(.pi / 2, 1, 0, 0)
      hinge.addSublayer(edge)
      back.transform = CATransform3DMakeRotation(.pi, 1, 0, 0)
      for part in [front, top] { part.contentsRect = CGRect(x: 0, y: 0, width: 1, height: 0.5) }
      for part in [back, bottom] { part.contentsRect = CGRect(x: 0, y: 0.5, width: 1, height: 0.5) }
      for fade in fades { fade.frame = CGRect(origin: .zero, size: CGSize(width: CANVAS_SIZE, height: CANVAS_SIZE)) }
      for shadow in [cast, crease] {
        shadow.colors = [0, 0.08, 0.27, 0.32, 0.13, 0].map { UIColor(white: 0, alpha: $0).cgColor }
      }
      cast.locations = [0, 0.23, 0.377, 0.49, 0.67, 1]
      crease.locations = [0, 0.29, 0.448, 0.459, 0.6, 1]
    }

    required init?(coder: NSCoder) { nil }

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
      cast.frame = CGRect(x: 0, y: center - radius, width: page.width, height: radius * 2.65)
      crease.frame = CGRect(x: 0, y: middle - 83 * depth, width: page.width, height: 181 * depth)
      for shadow in [cast, crease] { shadow.opacity = Float(min(1, depth * 1.4)) }
      hinge.transform = CATransform3DMakeRotation(-angle, 1, 0, 0)
      for side in [front, back] {
        side.borderWidth = depth * 1.4
        side.sublayers?.first?.opacity = Float(depth)
      }
    }
  }
}
