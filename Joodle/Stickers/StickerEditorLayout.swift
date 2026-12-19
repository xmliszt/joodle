import SwiftUI

struct StickerEditorLayout {
  struct Viewport: Hashable {
    let frame: CGRect
    let vertical: Bool
  }

  static let neighborScale: CGFloat = 0.63

  let viewport: Viewport
  var vertical: Bool { viewport.vertical }
  let pouch: CGRect
  let arm: CGRect
  let carousel: CGRect
  let label: CGRect
  let tipY: CGFloat
  let side: CGFloat
  let stride: CGFloat

  var edge: CGFloat { max(44, ((vertical ? carousel.height : carousel.width) - side) / 2) }

  func slot(at point: CGPoint) -> Int {
    let offset = vertical ? point.y : point.x
    let length = vertical ? carousel.height : carousel.width
    if offset < edge { return -1 }
    if offset >= length - edge { return 1 }
    return 0
  }

  func position(inWindow point: CGPoint) -> CGPoint {
    CGPoint(x: point.x - viewport.frame.minX, y: point.y - viewport.frame.minY)
  }

  init(size: CGSize, regular: Bool, eligible: Bool, tip: Bool, windowOrigin: CGPoint = .zero,
       padInsets: EdgeInsets? = nil) {
    let vertical: Bool
    if let padInsets {
      vertical = size.width > size.height + padInsets.top + padInsets.bottom
    } else {
      vertical = (regular && size.width >= 600) || (size.width >= 440 && size.height < 500)
    }
    viewport = Viewport(frame: CGRect(origin: windowOrigin, size: size), vertical: vertical)
    let width = size.width
    let height = max(120, size.height - 64)
    let margin: CGFloat = width < 600 ? 18 : 28
    let rail = min(86, max(56, width * 0.105))
    let space = eligible ? rail : 0
    let hint: CGFloat = tip ? 38 : 0
    let area: CGRect
    if vertical {
      let top = 58 + hint
      let available = height - hint
      let column = (width - space) * 0.5
      let caption = min(124, column * 0.31)
      area = CGRect(x: margin, y: top + 12, width: column - 2 * margin, height: available - 24)
      let start = padInsets.map { -$0.top } ?? top
      let span = padInsets.map { size.height + $0.top + $0.bottom } ?? available
      label = CGRect(x: column, y: start, width: caption, height: span)
      carousel = CGRect(x: label.maxX, y: start, width: column - caption - 6, height: span)
      side = min(carousel.width * 0.94, available * 0.54)
      stride = max(1, span * 0.46)
      tipY = 70
      arm = CGRect(x: width - rail, y: top + available * 0.09, width: rail, height: available * 0.82)
    } else {
      let art = max(88, min(width * 0.55, height * 0.31))
      let caption = min(54, height * 0.09)
      label = CGRect(x: 16, y: size.height - caption - 4, width: width - 32, height: caption)
      side = min(art * 0.94, width * 0.54)
      let spacing = side * (1 + Self.neighborScale) / 2 + 12
      stride = padInsets == nil ? max(1, width * 0.46) : spacing
      let span = padInsets == nil ? width : min(width, 3 * stride)
      carousel = CGRect(x: (width - span) / 2, y: label.minY - art, width: span, height: art)
      tipY = carousel.minY - hint / 2
      area = CGRect(x: margin, y: 72, width: width - 2 * margin - space, height: max(1, carousel.minY - hint - 88))
      arm = CGRect(x: width - rail - 6, y: area.minY, width: rail, height: area.height)
    }
    let fittedWidth = (width - rail) * (vertical ? 0.5 : 1) - 2 * margin
    let w = max(1, min(fittedWidth, area.height * StickerFootprint.pouchAspect))
    let h = w / StickerFootprint.pouchAspect
    pouch = CGRect(x: area.midX - w / 2, y: area.midY - h / 2, width: w, height: h)
  }
}
