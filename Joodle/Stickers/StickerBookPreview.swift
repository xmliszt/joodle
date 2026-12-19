import SwiftUI

struct StickerBookPreview: UIViewRepresentable {
  let url: URL
  let image: UIImage
  let darkBacking: Bool
  let share: () -> Void
  let delete: () -> Void
  var paused: Binding<Bool>?
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  func makeCoordinator() -> Coordinator { Coordinator(self) }

  func makeUIView(context: Context) -> Tile {
    let view = Tile()
    view.contentMode = .scaleAspectFit
    view.isUserInteractionEnabled = true
    view.layer.shadowColor = UIColor.black.cgColor
    view.layer.shadowRadius = darkBacking ? 1 : 2
    view.layer.shadowOpacity = darkBacking ? 1 : 0.24
    view.layer.shadowOffset = darkBacking ? .zero : CGSize(width: 0, height: 2)
    view.addInteraction(UIContextMenuInteraction(delegate: context.coordinator))
    return view
  }

  func sizeThatFits(_ proposal: ProposedViewSize, uiView: Tile, context: Context) -> CGSize? {
    proposal.replacingUnspecifiedDimensions()
  }

  func updateUIView(_ view: Tile, context: Context) {
    context.coordinator.parent = self
    if context.coordinator.activeMenu == nil { view.image = image }
  }

  final class Tile: UIImageView {
    var peel: StickerPeel? {
      didSet {
        oldValue?.remove()
        peel?.attach(to: self)
      }
    }

    override func layoutSubviews() {
      super.layoutSubviews()
      guard let peel, peel.bounds != bounds else { return }
      self.peel = nil
      for case let interaction as UIContextMenuInteraction in interactions {
        interaction.dismissMenu()
      }
    }
  }

  @MainActor
  final class Coordinator: NSObject, UIContextMenuInteractionDelegate {
    var parent: StickerBookPreview
    private(set) var activeMenu: UIContextMenuConfiguration?

    init(_ parent: StickerBookPreview) { self.parent = parent }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction,
      configurationForMenuAtLocation location: CGPoint) -> UIContextMenuConfiguration? {
      UIContextMenuConfiguration(actionProvider: { [parent] _ in
        UIMenu(children: [
          UIAction(title: String(localized: "Share"), image: UIImage(systemName: "square.and.arrow.up")) { _ in parent.share() },
          UIAction(title: String(localized: "Delete"), image: UIImage(systemName: "trash"),
            attributes: .destructive) { _ in parent.delete() },
        ])
      })
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configuration: UIContextMenuConfiguration,
      highlightPreviewForItemWithIdentifier identifier: NSCopying) -> UITargetedPreview? {
      guard let view = interaction.view as? Tile, let image = view.image,
        let preview = preview(interaction) else { return nil }
      guard activeMenu !== configuration else { return preview }
      activeMenu = configuration
      view.peel = nil
      parent.paused?.wrappedValue = true
      if !parent.reduceMotion, let sticker = SavedSticker(url: parent.url),
        let peel = StickerPeel(image: image, id: sticker.id, bounds: view.bounds) {
        view.peel = peel
        UIView.animate(withDuration: 0.38, delay: 0, options: [.curveEaseInOut, .beginFromCurrentState]) {
          peel.setLifted(true)
        }
      }
      return preview
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configuration: UIContextMenuConfiguration,
      dismissalPreviewForItemWithIdentifier identifier: NSCopying) -> UITargetedPreview? {
      preview(interaction)
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, willEndFor configuration: UIContextMenuConfiguration,
      animator: UIContextMenuInteractionAnimating?) {
      guard activeMenu === configuration else { return }
      let view = interaction.view as? Tile
      let finish = { [self] in
        guard activeMenu === configuration else { return }
        view?.peel = nil
        activeMenu = nil
        parent.paused?.wrappedValue = false
      }
      guard let animator else {
        finish()
        return
      }
      animator.addAnimations { [peel = view?.peel] in peel?.setLifted(false) }
      animator.addCompletion(finish)
    }

    private func preview(_ interaction: UIContextMenuInteraction) -> UITargetedPreview? {
      guard let view = interaction.view as? Tile, let image = view.image, view.window != nil else { return nil }
      view.layoutIfNeeded()
      let parameters = UIPreviewParameters()
      parameters.backgroundColor = .clear
      parameters.visiblePath = StickerPeel.visiblePath(image, in: view.bounds)
      parameters.shadowPath = UIBezierPath()
      return UITargetedPreview(view: view, parameters: parameters)
    }
  }
}

@MainActor
final class StickerPeel {
  static func visiblePath(_ image: UIImage, in bounds: CGRect) -> UIBezierPath? {
    let side = 128
    guard let source = image.cgImage, let context = bitmap(source, side: side),
      let pixels = context.data?.assumingMemoryBound(to: UInt8.self)
    else { return nil }
    let path = CGMutablePath()
    let scale = bounds.width / CGFloat(side)
    for row in 0..<side {
      var column = 0
      while column < side {
        let start = column
        while column < side, pixels[(row * side + column) * 4 + 3] > 0 { column += 1 }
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
  let bounds: CGRect
  private let x: CGFloat
  private let y: CGFloat
  private let edge: CGFloat
  private let depth: CGFloat

  init?(image: UIImage, id: UUID, bounds: CGRect) {
    let corner = id.uuid.15
    let x: CGFloat = corner & 1 == 0 ? 1 : -1
    let y: CGFloat = corner & 2 == 0 ? 1 : -1
    guard let source = image.cgImage,
      let range = Self.outerInkRange(source, x: x, y: y) else { return nil }
    self.x = x
    self.y = y
    self.bounds = bounds
    let side = bounds.width
    edge = range.upperBound
    depth = min(0.15, (edge - range.lowerBound) * 0.18)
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
    let fold = (lifted ? edge - depth : edge + 0.025) * bounds.width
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

  private static func outerInkRange(_ image: CGImage, x: CGFloat, y: CGFloat) -> ClosedRange<CGFloat>? {
    let side = 128
    guard let context = bitmap(image, side: side), let pixels = context.data?.assumingMemoryBound(to: UInt8.self)
    else { return nil }
    var occupied = [Bool](repeating: false, count: side * 2)
    for index in 0..<(side * side) where pixels[index * 4 + 3] > 32 {
      let column = x > 0 ? index % side : side - 1 - index % side
      let row = y > 0 ? index / side : side - 1 - index / side
      occupied[column + row + 1] = true
    }
    guard let last = occupied.lastIndex(of: true) else { return nil }
    var first = last
    while first > 0, occupied[first - 1] {
      first -= 1
    }
    guard last > first else { return nil }
    return (CGFloat(first - side) / CGFloat(side))...(CGFloat(last - side) / CGFloat(side))
  }
}
