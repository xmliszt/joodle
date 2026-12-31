import SwiftUI

struct PhotoStripLayout: Equatable {
  /// Width of the strip and side of the two square pictures printed on it.
  static let width: CGFloat = 108
  static let tabLength: CGFloat = 24
  /// Side of the tab's cut corners.
  static let cut: CGFloat = 22
  static let minimumPitch: CGFloat = 57

  var edge: Edge = .bottom
  /// Length of a step, and of the part of each picture that is on the strip.
  var pitch = PhotoStripLayout.width
  /// How far a pull goes past the last stop.
  var outward: CGFloat = 12
  /// Y that a strip at a side is centered on, in scene coordinates.
  var centerY: CGFloat?
  /// Side of the hint's arrow, seen from the canvas toward the strip's tab.
  var arrowEdge: HorizontalEdge = .trailing
  /// The zoom ruler that the strip slips away from while it is used.
  var crossedRuler: HorizontalEdge?

  /// The first stop at which the strip reaches the open Auto Trace levels, or `nil` where it stays clear of them.
  var stopAtAutoTraceLevels: PhotoStop?

  /// If `true`, the hint draws its shorter arrow.
  var short: Bool { pitch < 82 }

  /// Length of the whole strip: the tab and two pictures.
  var length: CGFloat { Self.tabLength + 2 * pitch }

  /// How much of a picture a short step leaves out at the canvas. The ring covers the next 24 pt,
  /// so the middle of the picture shows at rest.
  var cropped: CGFloat { max(0, (Self.width - pitch) / 2 - 12) }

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
        edge: .leading, pitch: PhotoStripLayout.minimumPitch, outward: 0,
        centerY: container.topOffset + Self.photoStripOffsetBelowFold,
        arrowEdge: .leading, crossedRuler: .leading)
    }
    if var below = photoStrip(room: roomBelowCanvas(in: context, container: container)) {
      below.stopAtAutoTraceLevels = stopAtAutoTraceLevels(of: below, in: context, container: container)
      below.arrowEdge = below.short && rulerEdge == .trailing ? .leading : .trailing
      return below
    }
    let side: HorizontalEdge = (sensorBarEdge ?? rulerEdge) == .leading ? .trailing : .leading
    let left = container.expandedCenterX - container.expandedWidth / 2 - context.safeArea.leading
    let right = context.size.width - context.safeArea.trailing - container.expandedCenterX - container.expandedWidth / 2
    let beside = (side == .leading ? left : right) - Self.stretchedRulerWidth
    guard var strip = photoStrip(room: beside) else { return nil }
    strip.edge = side == .leading ? .leading : .trailing
    strip.centerY = container.expandedCenterY
    strip.arrowEdge = controlsInSensorBar && side == .leading ? .leading : .trailing
    return strip
  }

  /// Return `container` with room below it for the shortest strip, where no edge has room for a strip.
  /// The space below the canvas gives first, then the canvas.
  func makingRoomForPhotoStrip(in context: LayoutContext, container: CanvasContainerMetrics) -> CanvasContainerMetrics {
    guard makesRoomForPhotoStrip,
          photoStrip(in: context, container: container, rulerEdge: .trailing) == nil else { return container }
    let missing = PhotoStripLayout(pitch: PhotoStripLayout.minimumPitch).length - roomBelowCanvas(in: context, container: container)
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

  private func stopAtAutoTraceLevels(
    of strip: PhotoStripLayout, in context: LayoutContext, container: CanvasContainerMetrics
  ) -> PhotoStop? {
    // A canvas that is not in the middle lies at the trailing side.
    let side = context.size.width - context.safeArea.trailing - container.expandedCenterX - cornerButtonMinInset
    let bottom = roomBelowCanvas(in: context, container: container) + context.safeArea.bottom - cornerButtonMinInset
    return [.tracing, .kept].first { stop in
      let end = PhotoStripLayout.tabLength + CGFloat(stop.rawValue) * strip.pitch
      return AutoTraceButton.levelOffsets.contains { offset in
        // Where the level's center lies from the middle of the strip's outer end.
        let x = side - offset.width, y = bottom - offset.height - end
        let fromSide = x - PhotoStripLayout.width / 2
        let fromCorner = (fromSide + PhotoStripLayout.cut + y) / 2.squareRoot()
        return max(fromSide, fromCorner, y) < AutoTraceButton.buttonDiameter / 2
      }
    }
  }

  private func photoStrip(room: CGFloat) -> PhotoStripLayout? {
    var strip = PhotoStripLayout(pitch: PhotoStripLayout.minimumPitch)
    guard strip.length <= room else { return nil }
    // Whole points keep a strip at rest sharp.
    let longest = ((room - PhotoStripLayout.tabLength - strip.outward) / 2).rounded(.down)
    strip.pitch = min(max(longest, strip.pitch), PhotoStripLayout.width)
    strip.outward = min(strip.outward, room - strip.length)
    return strip
  }
}
