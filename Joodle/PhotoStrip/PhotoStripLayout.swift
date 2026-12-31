import SwiftUI

/// Step length of the strip and the size of the two prints on it.
struct PhotoStripSize: Equatable {
  var pitch: CGFloat
  var sketchSide: CGFloat
  var printSide: CGFloat

  static let large = PhotoStripSize(pitch: 95, sketchSide: 57, printSide: 100)
  static let regular = PhotoStripSize(pitch: 84, sketchSide: 48, printSide: 100)
  static let short = PhotoStripSize(pitch: 61, sketchSide: 46, printSide: 88)
  static let shortest = PhotoStripSize(pitch: 57, sketchSide: 44, printSide: 80)

  /// If `true`, a step is too short to show the sketch above the grip, so the sketch sits beside it.
  var tight: Bool { pitch < 82 }

  /// Side of the card's cut corners.
  var cut: CGFloat { tight ? 13 : 22 }

  /// The small print from the lower left corner of the 108 pt wide card, just below the canvas at the middle stop.
  var sketchFrame: CGRect {
    CGRect(x: tight ? 55.5 - sketchSide : 54 - sketchSide / 2, y: pitch - 5 - sketchSide,
           width: sketchSide, height: sketchSide)
  }

  /// Length of the strip at the last stop: the tab and two steps.
  var reach: CGFloat { PhotoStripLayout.tabLength + 2 * pitch }
}

struct PhotoStripLayout: Equatable {
  static let tabLength: CGFloat = 24

  var edge: Edge = .bottom
  var size = PhotoStripSize.regular
  /// How far a pull goes past the last stop.
  var outward: CGFloat = 12
  /// Y that a strip at a side is centered on, in scene coordinates.
  var centerY: CGFloat?
  /// Side of the hint's arrow, seen from the canvas toward the strip's tab.
  var arrowEdge: HorizontalEdge = .trailing
  /// The zoom ruler that the strip slips away from while it is used.
  var crossedRuler: HorizontalEdge?

  /// If `true`, the strip slips in while the Auto Trace levels are open.
  var yieldsToAutoTrace: Bool { size.tight && edge == .bottom }

  func coordinate(_ point: CGPoint) -> CGFloat {
    switch edge {
    case .bottom: point.y
    case .top: -point.y
    case .trailing: point.x
    case .leading: -point.x
    }
  }

  var angle: Angle {
    switch edge {
    case .bottom: .zero
    case .top: .degrees(180)
    case .trailing: .degrees(-90)
    case .leading: .degrees(90)
    }
  }

  /// Return a screen offset in the coordinates of the turned card, so that shadows fall down at every edge.
  func onCard(x: CGFloat, y: CGFloat) -> CGSize {
    switch edge {
    case .bottom: CGSize(width: x, height: y)
    case .top: CGSize(width: -x, height: -y)
    case .trailing: CGSize(width: -y, height: x)
    case .leading: CGSize(width: y, height: -x)
    }
  }
}

extension LayoutSpec {
  /// How far a zoom ruler reaches into the screen while it is stretched.
  static let stretchedRulerWidth = CameraZoomSlider.panelWidth + EdgeDragReveal.overpullDimension
  /// Distance of the strip's middle from the top of a canvas below the fold.
  private static let photoStripOffsetBelowFold: CGFloat = 181.5
  /// Most that the canvas shrinks for the strip: what a centered canvas as tall as its window allows lacks.
  private static let maximumCanvasReduction: CGFloat = 41

  /// Return where the photo strip comes out and how long its steps are, or `nil` where no edge has room for it.
  func photoStrip(
    in context: LayoutContext, container: CanvasContainerMetrics, rulerEdge: HorizontalEdge
  ) -> PhotoStripLayout? {
    if canvasPlacement == .belowFold {
      return PhotoStripLayout(
        edge: .leading, size: .shortest, outward: 0,
        centerY: container.topOffset + Self.photoStripOffsetBelowFold,
        arrowEdge: .leading, crossedRuler: .leading)
    }
    let below = roomBelowCanvas(in: context, container: container)
    if let size = photoStripSize(room: below) {
      return PhotoStripLayout(
        size: size, outward: min(12, below - size.reach),
        arrowEdge: size.tight && rulerEdge == .trailing ? .leading : .trailing)
    }
    let side: HorizontalEdge = (sensorBarEdge ?? rulerEdge) == .leading ? .trailing : .leading
    let left = container.expandedCenterX - container.expandedWidth / 2 - context.safeArea.leading
    let right = context.size.width - context.safeArea.trailing - container.expandedCenterX - container.expandedWidth / 2
    let beside = (side == .leading ? left : right) - Self.stretchedRulerWidth
    guard let size = photoStripSize(room: beside) else { return nil }
    return PhotoStripLayout(
      edge: side == .leading ? .leading : .trailing, size: size, outward: min(12, beside - size.reach),
      centerY: container.expandedCenterY,
      arrowEdge: controlsInSensorBar && side == .leading ? .leading : .trailing)
  }

  /// Return `container` with room below it for the shortest strip, where no edge has room for a strip.
  /// The space below the canvas gives first, then the canvas.
  func makingRoomForPhotoStrip(in context: LayoutContext, container: CanvasContainerMetrics) -> CanvasContainerMetrics {
    guard makesRoomForPhotoStrip,
          photoStrip(in: context, container: container, rulerEdge: .trailing) == nil else { return container }
    let missing = PhotoStripSize.shortest.reach - roomBelowCanvas(in: context, container: container)
    let inset = canvasBottomInset(in: container)
    let spare = min(max(inset - canvasMinSideInset, 0), missing)
    let reduction = missing - spare
    guard reduction <= Self.maximumCanvasReduction else { return container }
    var smaller = container
    smaller.canvasHeightBudget = canvasDisplaySide(in: container) - reduction
    smaller.canvasBottomInset = inset - spare
    if let centerY = container.expandedCenterY {
      // The upper edge stays where it is.
      smaller.expandedCenterY = centerY - missing / 2
      smaller.expandedWidth = max(container.expandedWidth - reduction, Self.minimumCanvasToolbarContainerWidth)
      smaller.horizontalInset += (container.expandedWidth - smaller.expandedWidth) / 2
    }
    return smaller
  }

  /// Return the height left between a container with a three-line prompt and the bottom of the safe region.
  private func roomBelowCanvas(in context: LayoutContext, container: CanvasContainerMetrics) -> CGFloat {
    let height = canvasTopSpace + canvasDisplaySide(in: container) + canvasBottomInset(in: container) + Self.promptHeight
    let bottom = container.expandedCenterY.map { $0 + height / 2 }
      ?? container.topOffset + container.topContentInset + height
    return context.size.height - context.safeArea.bottom - bottom
  }

  private func photoStripSize(room: CGFloat) -> PhotoStripSize? {
    let sizes: [PhotoStripSize] = [.regular, .short, .shortest]
    return ((canvasDisplayMaxSide > CANVAS_SIZE ? [.large] : []) + sizes).first { $0.reach <= room }
  }
}
