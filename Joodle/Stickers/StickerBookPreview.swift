import SwiftUI

struct StickerBookPreview: UIViewRepresentable {
  let url: URL
  let image: UIImage
  let darkBacking: Bool
  let shredder: StickerShredder
  var paused: Binding<Bool>?
  var reflectionMask: CGImage?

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
    view.sticker = SavedSticker(url: url)
    view.shredder = shredder
    view.paused = paused
    if !view.lifted { view.art.image = image }
    view.reflectionMask = context.environment.accessibilityReduceMotion ? nil : reflectionMask
    shredder.register(view)
  }

  static func dismantleUIView(_ view: Tile, coordinator: ()) {
    view.shredder?.detach(view)
    view.reflectionMask = nil
  }

  final class Tile: UIView {
    let art = ShinyPreview.FoilView()
    weak var shredder: StickerShredder?
    var sticker: SavedSticker?
    var paused: Binding<Bool>?
    private(set) var samples: GravitySamples?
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
      case .ended: shredder.release(self, at: point)
      default: shredder.detach(self)
      }
    }

    override func didMoveToWindow() {
      super.didMoveToWindow()
      if window == nil { shredder?.detach(self) }
      updateReflection()
    }

    private func updateReflection() {
      if !lifted {
        art.showReflection(mask: reflectionMask, foil: reflectionMask == nil ? nil : StickerRenderer.foil)
        if reflectionMask == nil { art.tilt = nil }
      }
      let tracking = window != nil && reflectionMask != nil && !lifted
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
      return UIGraphicsImageRenderer(bounds: art.bounds).image { art.layer.render(in: $0.cgContext) }
    }
  }
}

@MainActor
final class StickerPeel {
  static func visiblePath(_ image: UIImage, in bounds: CGRect, peel: StickerPeel? = nil) -> UIBezierPath? {
    let side = 128
    guard let source = image.cgImage, let context = bitmap(source, side: side),
      let pixels = context.data?.assumingMemoryBound(to: UInt8.self)
    else { return nil }
    var ink = (0..<(side * side)).map { pixels[$0 * 4 + 3] > 0 }
    if let peel {
      let dx = Int(peel.x)
      let dy = Int(peel.y)
      let crease = Int(floor((peel.edge - peel.depth) * CGFloat(side)))
      for index in ink.indices where pixels[index * 4 + 3] > 0 {
        var column = index % side
        var row = index / side
        let distance = dx * (column - side / 2) + dy * (row - side / 2) + (dx + dy) / 2 - crease
        for _ in 0..<max(0, distance) {
          column -= dx
          row -= dy
          guard (0..<side).contains(column), (0..<side).contains(row) else { break }
          ink[row * side + column] = true
        }
      }
    }
    let path = CGMutablePath()
    let scale = bounds.width / CGFloat(side)
    for row in 0..<side {
      var column = 0
      while column < side {
        let start = column
        while column < side, ink[row * side + column] { column += 1 }
        if column > start {
          let run = CGRect(x: CGFloat(start) * scale, y: CGFloat(row) * scale,
            width: CGFloat(column - start) * scale, height: scale)
          path.addRect(run.insetBy(dx: -scale, dy: -scale).intersection(bounds))
        }
        column += 1
      }
    }
    return UIBezierPath(cgPath: path)
  }

  private let clip = UIView()
  private let back = UIView()
  private let bounds: CGRect
  private let x: CGFloat
  private let y: CGFloat
  private let edge: CGFloat
  private let depth: CGFloat

  init?(image: UIImage, id: UUID, bounds: CGRect) {
    let corner = id.uuid.15
    let x: CGFloat = corner & 1 == 0 ? 1 : -1
    let y: CGFloat = corner & 2 == 0 ? 1 : -1
    guard let source = image.cgImage,
      let fold = Self.foldGeometry(source, x: x, y: y) else { return nil }
    self.x = x
    self.y = y
    self.bounds = bounds
    let side = bounds.width
    edge = fold.edge
    depth = fold.depth
    clip.backgroundColor = .black
    clip.bounds.size = CGSize(width: side * 2, height: side * 2)
    clip.transform = CGAffineTransform(rotationAngle: atan2(-x, y))

    back.frame = bounds
    back.isUserInteractionEnabled = false
    back.layer.shadowOpacity = 0.45
    back.layer.shadowOffset = .zero
    back.layer.shadowRadius = side * 0.018
    let gradient = CAGradientLayer()
    gradient.frame = bounds
    gradient.colors = [0.68, 1, 0.86].map { UIColor(white: $0, alpha: 1).cgColor }
    gradient.startPoint = CGPoint(x: 0.5 + x * (edge - depth) / 2, y: 0.5 + y * (edge - depth) / 2)
    gradient.endPoint = CGPoint(x: 0.5 + x * edge / 2, y: 0.5 + y * edge / 2)
    let mask = CALayer()
    mask.frame = bounds
    mask.contents = source
    gradient.mask = mask
    back.layer.addSublayer(gradient)
    setLifted(false)
  }

  func attach(to view: UIView) {
    view.mask = clip
    view.addSubview(back)
  }

  func setLifted(_ lifted: Bool) {
    setProgress(lifted ? 1 : 0)
  }

  func setProgress(_ progress: CGFloat) {
    let fold = (edge + 0.025 - (depth + 0.025) * progress) * bounds.width
    let offset = fold / 2 - bounds.width / sqrt(2)
    clip.center = CGPoint(x: bounds.midX + x * offset, y: bounds.midY + y * offset)
    back.transform = CGAffineTransform(a: 0, b: -x * y, c: -x * y, d: 0, tx: x * fold, ty: y * fold)
  }

  func remove() {
    back.superview?.mask = nil
    back.removeFromSuperview()
  }

  private static func bitmap(_ image: CGImage, side: Int) -> CGContext? {
    guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8,
      bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return nil }
    context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
    return context
  }

  private static func foldGeometry(_ image: CGImage, x: CGFloat, y: CGFloat) -> (edge: CGFloat, depth: CGFloat)? {
    let side = 128
    guard let context = bitmap(image, side: side), let pixels = context.data?.assumingMemoryBound(to: UInt8.self)
    else { return nil }
    let stride = side + 2
    var ink = [Bool](repeating: false, count: stride * stride)
    var furthestAxis = 0
    for index in 0..<(side * side) where pixels[index * 4 + 3] > 0 {
      let column = x > 0 ? index % side : side - 1 - index % side
      let row = y > 0 ? index / side : side - 1 - index / side
      ink[(row + 1) * stride + column + 1] = pixels[index * 4 + 3] > 32
      furthestAxis = max(furthestAxis, column + 1, row + 1)
    }

    let neighbors = [-stride - 1, -stride, -stride + 1, -1, 1, stride - 1, stride, stride + 1]
    var edge: CGFloat = -1
    var crease = CGFloat(furthestAxis - side) / CGFloat(side)
    var stack: [Int] = []
    for start in ink.indices where ink[start] {
      ink[start] = false
      stack.append(start)
      var first = side * 2
      var last = 0
      while let index = stack.popLast() {
        let diagonal = index % stride + index / stride - 1
        first = min(first, diagonal)
        last = max(last, diagonal)
        for offset in neighbors where ink[index + offset] {
          ink[index + offset] = false
          stack.append(index + offset)
        }
      }
      let tip = CGFloat(last - side) / CGFloat(side)
      edge = max(edge, tip)
      crease = max(crease, tip - CGFloat(last - first) * 0.18 / CGFloat(side))
    }
    guard edge > crease else { return nil }
    return (edge, min(0.15, edge - crease))
  }
}
