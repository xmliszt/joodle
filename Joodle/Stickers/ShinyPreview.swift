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
    view.shine.mask = CALayer()
    view.shine.mask?.contents = mask.cgImage
    view.shine.colors = [0, 0.92, 0.08, 0.76, 0].map { UIColor.white.withAlphaComponent($0).cgColor }
    view.shine.locations = [0.31, 0.45, 0.54, 0.59, 0.62]
    view.layer.addSublayer(view.shine)
    return view
  }

  func sizeThatFits(_ proposal: ProposedViewSize, uiView: FoilView, context: Context) -> CGSize? {
    guard let width = proposal.width, let height = proposal.height else { return nil }
    let side = min(width, height)
    return CGSize(width: side, height: side)
  }

  func updateUIView(_ view: FoilView, context: Context) {
    view.tilt = motion.isActive ? StickerTilt(x: motion.gravityX, y: motion.gravityY, z: motion.gravityZ) : nil
    view.setNeedsLayout()
  }

  final class FoilView: UIImageView {
    let shine = CAGradientLayer()
    var tilt: StickerTilt?

    override func layoutSubviews() {
      super.layoutSubviews()
      let orientation = window?.windowScene?.effectiveGeometry.interfaceOrientation ?? .portrait
      let shift = tilt?.reflection(in: orientation) ?? 0
      CATransaction.begin()
      CATransaction.setDisableActions(true)
      shine.frame = bounds
      shine.mask?.frame = bounds
      shine.startPoint = CGPoint(x: shift, y: 0.25)
      shine.endPoint = CGPoint(x: shift + 1, y: 0.65)
      CATransaction.commit()
    }
  }
}
