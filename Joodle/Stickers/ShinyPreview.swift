import SwiftUI

struct StickerTilt {
  let x: Double
  let y: Double
  let z: Double

  func gravity(in orientation: UIInterfaceOrientation) -> CGPoint {
    let screen: (x: Double, y: Double)
    switch orientation {
    case .landscapeLeft: screen = (y, -x)
    case .landscapeRight: screen = (-y, x)
    case .portraitUpsideDown: screen = (-x, -y)
    default: screen = (x, y)
    }
    return CGPoint(x: screen.x, y: -screen.y)
  }

  func reflection(in orientation: UIInterfaceOrientation) -> CGFloat {
    let screen = gravity(in: orientation)
    let projection = 0.62 * screen.x - 0.25 * (screen.y + z)
    return 0.55 * tanh(projection / 0.55)
  }
}

struct ShinyPreview: UIViewRepresentable {
  let foil: UIImage
  let mask: UIImage
  @ObservedObject private var motion = MotionManager.shared

  func makeUIView(context: Context) -> FoilView {
    let view = FoilView(image: foil)
    view.showReflection(mask: mask.cgImage)
    return view
  }

  func sizeThatFits(_ proposal: ProposedViewSize, uiView: FoilView, context: Context) -> CGSize? {
    guard let width = proposal.width, let height = proposal.height else { return nil }
    let side = min(width, height)
    return CGSize(width: side, height: side)
  }

  func updateUIView(_ view: FoilView, context: Context) {
    view.tilt = motion.isActive ? StickerTilt(x: motion.gravityX, y: motion.gravityY, z: motion.gravityZ) : nil
  }

  final class FoilView: UIImageView {
    private var shine: CAGradientLayer?
    var tilt: StickerTilt? {
      didSet { setNeedsLayout() }
    }

    func showReflection(mask: CGImage?, foil: UIImage? = nil) {
      guard let mask else {
        shine?.superlayer?.removeFromSuperlayer()
        shine = nil
        return
      }
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      if shine == nil {
        let surface = CALayer()
        let shine = CAGradientLayer()
        surface.mask = CALayer()
        surface.contents = foil?.cgImage
        shine.colors = StickerRenderer.reflectionColors.map(\.cgColor)
        shine.locations = StickerRenderer.reflectionStops.map { NSNumber(value: Double($0)) }
        surface.addSublayer(shine)
        layer.addSublayer(surface)
        self.shine = shine
      }
      shine?.superlayer?.mask?.contents = mask
      CATransaction.commit()
      setNeedsLayout()
    }

    override func layoutSubviews() {
      super.layoutSubviews()
      guard let shine, let surface = shine.superlayer else { return }
      let orientation = window?.windowScene?.effectiveGeometry.interfaceOrientation ?? .portrait
      let shift = tilt?.reflection(in: orientation) ?? 0
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      surface.frame = bounds
      surface.mask?.frame = bounds
      shine.frame = bounds
      shine.startPoint = CGPoint(x: shift, y: 0.25)
      shine.endPoint = CGPoint(x: shift + 1, y: 0.65)
      CATransaction.commit()
    }
  }
}
