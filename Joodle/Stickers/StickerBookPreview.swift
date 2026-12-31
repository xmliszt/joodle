import SwiftUI

struct StickerBookPreview: UIViewRepresentable {
  let item: StickerBookItem
  let image: UIImage
  let darkBacking: Bool
  let shredder: StickerShredder
  var paused: Binding<Bool>?
  var reflectionMask: CGImage?
  let holdsPhoto: Bool
  var playing = true

  func makeUIView(context: Context) -> Tile {
    let view = Tile()
    view.art.contentMode = .scaleAspectFit
    view.addSubview(view.art)
    view.art.layer.shadowColor = UIColor.black.cgColor
    view.art.layer.shadowRadius = darkBacking ? 1 : 2
    view.art.layer.shadowOpacity = darkBacking ? 1 : 0.24
    view.art.layer.shadowOffset = darkBacking ? .zero : CGSize(width: 0, height: 2)
    let press = UILongPressGestureRecognizer(target: view, action: #selector(Tile.press))
    press.minimumPressDuration = 0.27
    press.allowableMovement = 12
    view.addGestureRecognizer(press)
    return view
  }

  func sizeThatFits(_ proposal: ProposedViewSize, uiView: Tile, context: Context) -> CGSize? {
    proposal.replacingUnspecifiedDimensions()
  }

  func updateUIView(_ view: Tile, context: Context) {
    view.item = item
    view.shredder = shredder
    view.paused = paused
    if !view.lifted { view.art.image = image }
    view.holdsPhoto = holdsPhoto
    view.setReflection(mask: reflectionMask, moving: playing && !context.environment.accessibilityReduceMotion)
    shredder.register(view)
  }

  static func dismantleUIView(_ view: Tile, coordinator: ()) {
    view.shredder?.detach(view)
    view.reflectionMask = nil
  }

  final class Tile: UIView {
    let art = ShinyPreview.FoilView()
    weak var shredder: StickerShredder?
    var item: StickerBookItem?
    var paused: Binding<Bool>?
    private(set) var samples: GravitySamples?
    /// If `true`, the image has no still shine, so its reflection stays when it does not move.
    var holdsPhoto = false
    private var moving = true {
      didSet { if moving != oldValue { updateReflection() } }
    }
    var reflectionMask: CGImage? {
      didSet {
        guard reflectionMask !== oldValue else { return }
        updateReflection()
      }
    }
    var lifted = false {
      didSet {
        paused?.wrappedValue = lifted
        updateReflection()
      }
    }

    @objc func press(_ gesture: UILongPressGestureRecognizer) {
      guard let shredder else { return }
      let point = gesture.location(in: shredder)
      switch gesture.state {
      case .began: shredder.lift(self, at: point)
      case .changed: shredder.move(self, to: point)
      case .ended: shredder.release(self)
      default: shredder.detach(self)
      }
    }

    override func didMoveToWindow() {
      super.didMoveToWindow()
      if window == nil { shredder?.detach(self) }
      updateReflection()
    }

    func setReflection(mask: CGImage?, moving: Bool) {
      self.moving = moving
      reflectionMask = moving || holdsPhoto ? mask : nil
    }

    private func updateReflection() {
      if !lifted {
        art.showReflection(mask: reflectionMask, foil: reflectionMask == nil || holdsPhoto ? nil : StickerRenderer.foil)
        if reflectionMask == nil { art.tilt = nil }
      }
      let tracking = window != nil && reflectionMask != nil && moving && !lifted
      guard tracking != (samples != nil) else { return }
      if tracking {
        let observer = GravitySamples { [weak self] gravity in
          self?.art.tilt = gravity.map { StickerTilt(x: $0.x, y: $0.y, z: $0.z) }
        }
        samples = observer
        MotionManager.shared.startUpdates()
        MotionManager.shared.observeGravity(observer)
      } else {
        samples = nil
        MotionManager.shared.stopUpdates()
        if !lifted { art.tilt = nil }
      }
    }

    override func layoutSubviews() {
      super.layoutSubviews()
      if art.bounds.size != bounds.size { shredder?.detach(self) }
      art.frame = bounds
    }

    var frozenImage: UIImage? {
      guard reflectionMask != nil else { return art.image }
      art.layoutIfNeeded()
      let opacity = art.layer.shadowOpacity
      art.layer.shadowOpacity = 0
      defer { art.layer.shadowOpacity = opacity }
      // Screen pixels can make a tile a pixel wider than high. The shredder cuts only square images.
      let side = max(art.bounds.width, art.bounds.height)
      return UIGraphicsImageRenderer(size: CGSize(width: side, height: side)).image { art.layer.render(in: $0.cgContext) }
    }
  }
}
