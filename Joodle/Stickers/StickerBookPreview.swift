import SwiftUI

struct StickerBookPreview: UIViewRepresentable {
  let image: UIImage
  let darkBacking: Bool
  let share: () -> Void
  let delete: () -> Void
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  func makeCoordinator() -> Coordinator { Coordinator(self) }

  func makeUIView(context: Context) -> UIImageView {
    let view = UIImageView()
    view.contentMode = .scaleAspectFit
    view.isUserInteractionEnabled = true
    view.layer.shadowColor = UIColor.black.cgColor
    view.layer.shadowRadius = darkBacking ? 1 : 2
    view.layer.shadowOpacity = darkBacking ? 1 : 0.24
    view.layer.shadowOffset = darkBacking ? .zero : CGSize(width: 0, height: 2)
    view.addInteraction(UIContextMenuInteraction(delegate: context.coordinator))
    return view
  }

  func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIImageView, context: Context) -> CGSize? {
    proposal.replacingUnspecifiedDimensions()
  }

  func updateUIView(_ view: UIImageView, context: Context) {
    context.coordinator.parent = self
    if !context.coordinator.lifted { view.image = image }
  }

  @MainActor
  final class Coordinator: NSObject, UIContextMenuInteractionDelegate {
    var parent: StickerBookPreview
    var lifted = false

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
      preview(interaction, lifting: true)
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, configuration: UIContextMenuConfiguration,
      dismissalPreviewForItemWithIdentifier identifier: NSCopying) -> UITargetedPreview? {
      preview(interaction, lifting: false)
    }

    func contextMenuInteraction(_ interaction: UIContextMenuInteraction, willEndFor configuration: UIContextMenuConfiguration,
      animator: UIContextMenuInteractionAnimating?) {
      lifted = false
      (interaction.view as? UIImageView)?.image = parent.image
    }

    private func preview(_ interaction: UIContextMenuInteraction, lifting: Bool) -> UITargetedPreview? {
      guard let view = interaction.view as? UIImageView, view.window != nil else { return nil }
      lifted = lifting
      let image = lifting && !parent.reduceMotion ? StickerPeel.image(parent.image) : parent.image
      view.image = image
      let parameters = UIPreviewParameters()
      parameters.backgroundColor = .clear
      parameters.visiblePath = StickerPeel.visiblePath(image, in: view.bounds)
      parameters.shadowPath = UIBezierPath()
      return UITargetedPreview(view: view, parameters: parameters)
    }
  }
}

enum StickerPeel {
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

  static func image(_ image: UIImage) -> UIImage {
    let side = image.size.width
    guard let source = image.cgImage, let edge = diagonalRange(source) else { return image }
    let depth = min(0.12, (edge.upperBound - edge.lowerBound) * 0.15) * side
    let fold = edge.upperBound * side - depth
    let bounds = CGRect(origin: .zero, size: image.size)
    let format = UIGraphicsImageRendererFormat()
    format.scale = image.scale
    return UIGraphicsImageRenderer(size: image.size, format: format).image { renderer in
      let context = renderer.cgContext
      context.move(to: .zero)
      context.addLine(to: CGPoint(x: fold, y: 0))
      context.addLine(to: CGPoint(x: 0, y: fold))
      context.clip()
      image.draw(in: bounds)

      context.concatenate(CGAffineTransform(a: 0, b: -1, c: -1, d: 0, tx: fold, ty: fold))
      context.setShadow(offset: CGSize(width: -1, height: -2), blur: side * 0.018,
        color: UIColor.black.withAlphaComponent(0.4).cgColor)
      context.beginTransparencyLayer(auxiliaryInfo: nil)
      image.draw(in: bounds)
      context.setBlendMode(.sourceAtop)
      let colors = [UIColor(white: 0.72, alpha: 0.9).cgColor, UIColor.white.cgColor,
                    UIColor(white: 0.88, alpha: 0.95).cgColor]
      if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: nil) {
        let start = fold / 2
        let end = start + depth / 2
        context.drawLinearGradient(gradient, start: CGPoint(x: start, y: start), end: CGPoint(x: end, y: end),
          options: .drawsAfterEndLocation)
      }
      context.endTransparencyLayer()
    }
  }

  private static func bitmap(_ image: CGImage, side: Int) -> CGContext? {
    guard let context = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8,
      bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
    else { return nil }
    context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
    return context
  }

  private static func diagonalRange(_ image: CGImage) -> ClosedRange<CGFloat>? {
    let side = 64
    guard let context = bitmap(image, side: side), let pixels = context.data?.assumingMemoryBound(to: UInt8.self)
    else { return nil }
    var first = side * 2
    var last = 0
    for index in 0..<(side * side) where pixels[index * 4 + 3] > 32 {
      let diagonal = index % side + index / side + 1
      first = min(first, diagonal)
      last = max(last, diagonal)
    }
    guard last > first else { return nil }
    return (CGFloat(first) / CGFloat(side))...(CGFloat(last) / CGFloat(side))
  }
}
