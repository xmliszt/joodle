//
//  LayoutSpec.swift
//  Joodle
//
//  Layout tokens for one screen shape. `resolve` is the only place a
//  `LayoutClass` turns into numbers; views read the result from the
//  environment and never branch on device or class themselves.
//

import SwiftUI

struct LayoutSpec: Equatable {
  /// Floating header over the year grid, including the space the grid scrolls under.
  var headerHeight: CGFloat = 100
  /// Space between the header and the year grid that keeps a selected day
  /// in the first row out of the header's fade.
  var gridTopPadding: CGFloat = 36

  /// Side padding of the year grid inside its container.
  var gridHorizontalPadding: CGFloat = 40
  /// Cap on the grid's width on wide containers; 0 means none. Leftover width
  /// becomes side margin, so seven weekday dots never spread across an iPad.
  var gridMaxWidth: CGFloat = 0

  /// The grid's side padding in a container of `width`, honoring the cap.
  func gridHorizontalPadding(forContainerWidth width: CGFloat) -> CGFloat {
    guard gridMaxWidth > 0 else { return gridHorizontalPadding }
    return max(gridHorizontalPadding, (width - gridMaxWidth) / 2)
  }

  /// Direction the grid / entry split runs in.
  var splitAxis: Axis = .vertical
  /// Fraction of the split given to the grid when the entry panel first shows;
  /// also the middle snap point.
  var splitDefaultPosition: CGFloat = 0.5
  /// Grid fraction at the tallest entry-panel snap.
  var splitExpandedPosition: CGFloat = 0.15
  /// Dragging past this fraction dismisses the entry panel.
  var splitDismissPosition: CGFloat = 0.6

  /// Positions the drag handle settles on; 1.0 is grid fullscreen.
  var splitSnapPositions: [CGFloat] { [splitExpandedPosition, splitDefaultPosition, 1.0] }
  /// `true` if a drag handle resizes the split; `false` when the grid and the
  /// entry panel keep fixed columns and the entry panel always shows.
  var splitIsResizable = true
  /// Width of the gap between the two panels, where the handle sits.
  var splitHandleThickness: CGFloat = 20

  /// Return the grid column's width on a fixed split, where the two panels
  /// share `sharedWidth` after the gap. On a hinge the gap sits on the fold.
  func fixedSplitGridWidth(sharedWidth: CGFloat, in context: LayoutContext) -> CGFloat {
    guard let hinge = context.hinge, hinge.axis == .vertical else { return sharedWidth * splitDefaultPosition }
    return min(max(hinge.position - context.safeArea.leading - splitHandleThickness / 2, 0), sharedWidth)
  }

  /// How much smaller the split panels' corners are than the screen corners
  /// they echo, so they read as concentric.
  var splitPanelCornerCompensation: CGFloat = 5

  /// Corner radius of both panels where they meet a fixed split's seam.
  var splitSeamCornerRadius: CGFloat = 28

  /// Return the corner radii of the split panels: the safe region's corners
  /// inset by `splitPanelCornerCompensation`, or `splitSeamCornerRadius` on
  /// every corner when the split is not resizable.
  func splitPanelCornerRadii(in context: LayoutContext) -> RectangleCornerRadii {
    guard splitIsResizable else { return RectangleCornerRadii(uniform: splitSeamCornerRadius) }
    return context.safeRegionCornerRadii.inset(by: splitPanelCornerCompensation)
  }

  /// Side of the Duo's sensor bar, nil on a screen without one.
  var sensorBarEdge: HorizontalEdge?

  /// `true` if icon buttons are toolbar items in the navigation bar; `false`
  /// when they stay in the content.
  var controlsInSensorBar: Bool { sensorBarEdge != nil }

  /// Edges the zoom rulers run past the safe area on. They end at the sensor bar.
  var edgeControlUnsafeEdges: Edge.Set { controlsInSensorBar ? .vertical : .all }

  /// Where the floating canvas container opens.
  enum CanvasPlacement: Equatable {
    /// Under the island or the top safe area, spanning the scene.
    case top
    /// Inside the entry panel of a side-by-side split.
    case entryPanel
    /// Over the middle of the scene, as large as its height allows.
    case centered
    /// In the half of the screen below a horizontal fold.
    case belowFold
  }
  var canvasPlacement: CanvasPlacement = .top

  /// Side inset of the floating canvas container on screens without an island
  /// (island devices derive it from the cutout frame instead).
  var canvasContainerInsetWithoutIsland: CGFloat = 10
  /// Padding between the container edge and the canvas inside it.
  var canvasContainerContentPadding: CGFloat = 8
  /// Cap on the floating canvas container's width; 0 means span the scene.
  /// On wide shapes the container floats centered at this width instead.
  var canvasContainerMaxWidth: CGFloat = 0
  /// Corner radius of the container when it floats narrower than the scene,
  /// where concentricity with the screen corners no longer applies.
  var canvasContainerFloatingCornerRadius: CGFloat = 44
  /// Largest side the canvas is *displayed* at; 0 keeps it at `CANVAS_SIZE`.
  /// Strokes always live in the 342pt space and scale up for display, so a
  /// bigger canvas never changes stored data.
  var canvasDisplayMaxSide: CGFloat = 0
  /// Smallest gap kept between the displayed canvas and the container edge.
  var canvasMinSideInset: CGFloat = 16
  /// Height of the container's chrome around the canvas (button row, top and
  /// bottom insets), used to keep a docked container inside its column.
  var canvasContainerChromeHeight: CGFloat = 100
  static let minimumCanvasToolbarContainerWidth: CGFloat = 300
  /// If `true`, the canvas and the space below it give up height where the photo strip has no room.
  var makesRoomForPhotoStrip = false
  /// On a side-by-side split the container docks inside the entry column,
  /// this far from the column's edges.
  var canvasDockInset: CGFloat = 12
  /// A `.centered` container stays this far inside the safe region, leaving
  /// room for the rotation ring and the controls along the screen edges.
  var canvasCenteredInsets = EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12)
  /// Floor for the container's corner radius where the corners it echoes are
  /// too tight to stay concentric (iPads echo an 18pt screen, the Duo cover's
  /// hinge side 8pt).
  var canvasDockMinCornerRadius: CGFloat = 16

  var preferredCanvasSide: CGFloat {
    canvasDisplayMaxSide > 0 ? canvasDisplayMaxSide : CANVAS_SIZE
  }

  func canvasDisplaySide(containerWidth: CGFloat) -> CGFloat {
    let inset = canvasDisplayMaxSide > CANVAS_SIZE
      ? max(canvasMinSideInset, canvasContainerContentPadding) : canvasContainerContentPadding
    return max(min(preferredCanvasSide, containerWidth - inset * 2), 0)
  }

  func canvasDisplaySide(in container: CanvasContainerMetrics) -> CGFloat {
    min(canvasDisplaySide(containerWidth: container.expandedWidth), container.canvasHeightBudget)
  }

  func canvasBottomInset(in container: CanvasContainerMetrics) -> CGFloat {
    if let inset = container.canvasBottomInset { return inset }
    let side = canvasDisplaySide(in: container)
    let sideInset = (container.expandedWidth - side) / 2
    return min(sideInset, container.canvasHeightBudget - side + canvasMinSideInset)
  }

  func onboardingCanvasSide(in size: CGSize, horizontalPadding: CGFloat) -> CGFloat {
    let preferredSide = min(preferredCanvasSide, max(size.height - 420, CANVAS_SIZE))
    let heightBudget = size.height - 230
    return max(min(preferredSide, size.width - horizontalPadding * 2, heightBudget), 0)
  }

  /// Bottom inset of the edge-hugging camera and photo controls.
  var edgeControlBottomInset: CGFloat = 80
  /// If `true`, the screen is too short for the photo's rulers under the rotation ring, so they take the space that is left.
  var photoRulersFitUnderRing = false
  /// Bottom inset of the camera shutter.
  var shutterBottomInset: CGFloat = 32
  /// Bottom inset of the move-doodle instruction bar.
  var moveBarBottomInset: CGFloat = 40

  /// Floor for the corner-docked button's inset from both edges. Well above
  /// any display radius, because touches that start near the home indicator
  /// are held back by the system and feel laggy.
  var cornerButtonMinInset: CGFloat = 80
  /// Widest a column of text and controls grows on full-screen pages such as
  /// onboarding; 0 lets it span the screen.
  var readableContentMaxWidth: CGFloat = 0

  /// Spring every layout-class change rides: a fold, an unfold, a rotation
  /// into a different class. Same-class resizes (a multitasking drag) snap,
  /// except where the canvas makes room for the photo strip.
  var transitionResponse: CGFloat = 0.36
  var transitionDampingFraction: CGFloat = 0.8

  var transitionAnimation: Animation {
    .spring(response: transitionResponse, dampingFraction: transitionDampingFraction)
  }

  /// Return the part of a side's safe-area `inset` that is the sensor bar: all
  /// of it or 0. Only the Duo's sensor bar gives an inset this wide.
  static func sensorBarInset(_ inset: CGFloat) -> CGFloat { inset >= 60 ? inset : 0 }

  /// Return the part of a navigation stack's `bounds` under the sensor bar,
  /// empty where there is none. On the left in Split View the stack's own safe
  /// area leaves the bar out.
  static func sensorBarFrame(
    in bounds: CGRect, safeArea: UIEdgeInsets, verticalBarEdge: HorizontalEdge?
  ) -> CGRect {
    let left = verticalBarEdge == .leading
      ? ScreenHardware.Duo.sensorBarWidth : sensorBarInset(safeArea.left)
    guard left == 0 else { return CGRect(x: 0, y: 0, width: left, height: bounds.height) }
    let right = sensorBarInset(safeArea.right)
    return CGRect(x: bounds.width - right, y: 0, width: right, height: bounds.height)
  }

  /// Added height of an inspiration prompt with three lines.
  static let promptHeight: CGFloat = 78
  /// Space above the canvas inside its container: the button row, or a margin when the buttons are in the sensor bar.
  var canvasTopSpace: CGFloat { controlsInSensorBar ? 24 : 84 }

  struct RulerPlacement: Equatable {
    var height: CGFloat = CameraZoomSlider.tabHeight
    var bottomInset: CGFloat

    func top(in sceneHeight: CGFloat) -> CGFloat { sceneHeight - bottomInset - height }

    /// Return the center of the Auto Trace button, which moves down with a short ruler.
    func autoTraceY(in sceneHeight: CGFloat, inset: CGFloat) -> CGFloat {
      max(sceneHeight - inset, top(in: sceneHeight) + 80)
    }
  }

  /// Shortest zoom ruler that still shows ticks above and below its value.
  private static let minimumRulerHeight: CGFloat = 100

  /// Return the place of the photo's zoom rulers when the rotation ring ends at `ringBottom`.
  func photoRulers(sceneHeight: CGFloat, ringBottom: CGFloat) -> RulerPlacement {
    let usual = RulerPlacement(bottomInset: edgeControlBottomInset)
    let top = ringBottom + 5
    let height = sceneHeight - 1 - top
    guard photoRulersFitUnderRing, top > usual.top(in: sceneHeight), height >= Self.minimumRulerHeight else { return usual }
    return RulerPlacement(height: min(height, CameraZoomSlider.tabHeight), bottomInset: 1)
  }

  static func resolve(_ context: LayoutContext) -> LayoutSpec {
    var spec = LayoutSpec()
    spec.makesRoomForPhotoStrip = context.idiom == .pad
    // The system lays a navigation bar's items out down the sensor bar.
    if sensorBarInset(context.safeArea.trailing) > 0 {
      spec.sensorBarEdge = .trailing
    } else if sensorBarInset(context.safeArea.leading) > 0 {
      spec.sensorBarEdge = .leading
    }
    // Controls that do not fit in the sensor bar move to a row above the header, which pushes it down.
    if spec.controlsInSensorBar { spec.gridTopPadding = 62 }
    switch context.layoutClass {
    case .compact, .phone:
      // The shipped phone layout, except that a Duo scene this narrow is too
      // short for the zoom ruler to clear the canvas from the usual height, and
      // other compact scenes fit the photo's rulers under the rotation ring.
      if spec.controlsInSensorBar {
        spec.edgeControlBottomInset = 8
      } else {
        spec.photoRulersFitUnderRing = context.layoutClass == .compact
      }
    case .regular:
      // Stacked like a phone, but the grid stops spreading and the canvas
      // container floats instead of spanning the scene, with a larger canvas.
      spec.gridMaxWidth = 520
      spec.canvasContainerMaxWidth = 480
      spec.canvasDisplayMaxSide = 448
      spec.readableContentMaxWidth = 560
      spec.canvasContainerInsetWithoutIsland = 24
      // Folded into a tabletop, the lower half lies on the table: the place
      // to draw with a pencil.
      if let hinge = context.hinge, hinge.axis == .horizontal, hinge.posture == .folded {
        spec.canvasPlacement = .belowFold
      } else if context.hinge == nil {
        spec.centerCanvasOnUnfoldableScreen()
      }
    case .wide:
      // Grid leading, entry panel trailing, in fixed columns: the screen is
      // already two panes, and on the Duo the fold divides them.
      spec.splitAxis = .horizontal
      spec.splitIsResizable = false
      spec.splitHandleThickness = 8
      spec.readableContentMaxWidth = 560
      spec.gridMaxWidth = 520
      spec.canvasContainerMaxWidth = 480
      // Docked in the entry column, the canvas fills the container whatever
      // the column's width, so the cap is only a sanity bound.
      spec.canvasDisplayMaxSide = 720
      // A flat Duo has room to open the canvas across the fold; folded like a
      // book it stays in the entry column, with tighter padding so the
      // canvas gains what it can.
      if let hinge = context.hinge, hinge.axis == .vertical {
        switch hinge.posture {
        case .flat:
          spec.canvasPlacement = .centered
        case .folded:
          spec.canvasPlacement = .entryPanel
          spec.canvasDockInset = 6
          spec.canvasMinSideInset = 8
        }
      } else {
        spec.centerCanvasOnUnfoldableScreen()
      }
      // With the status bar hidden behind the open canvas these screens have
      // no top inset, so the seat needs its own breathing room.
      spec.canvasContainerInsetWithoutIsland = 24
    }
    return spec
  }

  /// Open the canvas large over the middle of a screen that cannot fold. The
  /// insets clear the rotation ring plus the zoom ruler at the sides and the
  /// shutter and auto-trace button at the bottom.
  private mutating func centerCanvasOnUnfoldableScreen() {
    canvasPlacement = .centered
    canvasDisplayMaxSide = 720
    canvasCenteredInsets = EdgeInsets(top: 36, leading: 84, bottom: 120, trailing: 84)
  }
}

// MARK: - Floating canvas container

/// Geometry of the floating canvas container, shared by the container view and
/// the canvas it hosts so both agree on insets and concentric rounding.
struct CanvasContainerMetrics: Equatable {
  /// Inset from the safe region's side edges while expanded.
  var horizontalInset: CGFloat
  /// Y where the container's top edge sits while expanded.
  var topOffset: CGFloat
  /// Height reserved at the top so content never draws under the cutout.
  var topContentInset: CGFloat
  /// Where the collapsed container hides, in scene coordinates: the island
  /// capsule, the Duo cover's camera hole, or nil when there is nothing to hide
  /// behind and it collapses to a point.
  var collapsedFrame: CGRect?
  /// Container corners, concentric with the screen's.
  var cornerRadii: RectangleCornerRadii
  /// Corner radius of the content clipped inside the container's padding.
  var contentCornerRadius: CGFloat
  /// Container width while expanded.
  var expandedWidth: CGFloat
  /// Horizontal center of the expanded container, in scene coordinates: the
  /// middle of the safe region, so a side sensor bar pushes it over.
  var expandedCenterX: CGFloat
  /// Y the expanded container centers on whatever its drawn height, in scene
  /// coordinates; nil when it hangs from `topOffset`.
  var expandedCenterY: CGFloat? = nil
  var canvasHeightBudget: CGFloat = .infinity
  /// Space below the canvas; `nil` derives it from the width and the height budget.
  var canvasBottomInset: CGFloat? = nil

  /// If `true`, the canvas and the space below it gave up height for the photo strip.
  var madeRoomForPhotoStrip: Bool { canvasBottomInset != nil }

  var collapsedSize: CGSize { collapsedFrame?.size ?? .zero }
}

extension LayoutSpec {
  /// Container geometry for `canvasPlacement`. `dock` is the entry panel's
  /// frame in scene coordinates; without it an `.entryPanel` container opens
  /// at the top instead.
  func canvasContainer(in context: LayoutContext, dockedTo dock: CGRect? = nil) -> CanvasContainerMetrics {
    makingRoomForPhotoStrip(in: context, container: largestCanvasContainer(in: context, dockedTo: dock))
  }

  /// Container geometry before an iPad window makes room for the photo strip.
  func largestCanvasContainer(in context: LayoutContext, dockedTo dock: CGRect? = nil) -> CanvasContainerMetrics {
    switch canvasPlacement {
    case .entryPanel:
      if let dock, dock.width > canvasDockInset * 2 {
        return dockedCanvasContainer(in: context, panel: dock)
      }
    case .belowFold:
      if let hinge = context.hinge, hinge.axis == .horizontal {
        let lowerHalf = CGRect(
          x: context.safeArea.leading, y: hinge.position,
          width: context.size.width - context.safeArea.leading - context.safeArea.trailing,
          height: context.size.height - hinge.position)
        return dockedCanvasContainer(in: context, panel: lowerHalf)
      }
    case .centered:
      return centeredCanvasContainer(in: context)
    case .top:
      break
    }
    let island = context.cutout.dynamicIslandFrame
    let concealing = context.cutout.concealingFrame
    let edgeInset = island?.origin.y ?? canvasContainerInsetWithoutIsland
    // The container lives in the horizontally safe region: on the Duo cover
    // the trailing sensor bar is a safe-area inset, not usable width.
    let safeWidth = max(context.size.width - context.safeArea.leading - context.safeArea.trailing, 0)
    let safeCenterX = context.safeArea.leading + safeWidth / 2
    let spanningWidth = max(safeWidth - edgeInset * 2, 0)
    // Capped: the container floats centered, narrower than the scene, with its
    // own rounding since it no longer hugs the screen corners.
    let isCapped = canvasContainerMaxWidth > 0 && canvasContainerMaxWidth < spanningWidth
    let expandedWidth = isCapped ? canvasContainerMaxWidth : spanningWidth
    let cornerRadii = isCapped
      ? RectangleCornerRadii(uniform: canvasContainerFloatingCornerRadius)
      : context.safeRegionCornerRadii.inset(by: edgeInset).floored(at: canvasDockMinCornerRadius)
    let topOffset = island?.origin.y ?? max(context.safeArea.top, canvasContainerInsetWithoutIsland)
    let topContentInset = island?.height ?? 0
    return CanvasContainerMetrics(
      horizontalInset: isCapped ? (safeWidth - expandedWidth) / 2 : edgeInset,
      // Below the island, else just under the top safe area; never flush with
      // the top edge on a screen whose status bar lives elsewhere.
      topOffset: topOffset,
      topContentInset: topContentInset,
      collapsedFrame: concealing,
      cornerRadii: cornerRadii,
      contentCornerRadius: max(cornerRadii.maxRadius - canvasContainerContentPadding, 0),
      expandedWidth: expandedWidth,
      expandedCenterX: safeCenterX,
      canvasHeightBudget: context.idiom == .pad
        ? max(context.size.height - context.safeArea.bottom - topOffset - topContentInset - canvasContainerChromeHeight, 0)
        : .infinity
    )
  }

  private func centeredCanvasContainer(in context: LayoutContext) -> CanvasContainerMetrics {
    let insets = canvasCenteredInsets
    let minX = context.safeArea.leading + insets.leading
    let maxX = context.size.width - context.safeArea.trailing - insets.trailing
    let minY = context.safeArea.top + insets.top
    let maxY = context.size.height - context.safeArea.bottom - insets.bottom
    let heightBudget = maxY - minY - canvasContainerChromeHeight
    // Centered on a vertical fold, else on the region; either way only as
    // wide as the nearer edge allows.
    let centerX = context.hinge.flatMap { $0.axis == .vertical ? $0.position : nil } ?? (minX + maxX) / 2
    let halfSpan = min(centerX - minX, maxX - centerX)
    let minimumWidth = context.idiom == .pad ? Self.minimumCanvasToolbarContainerWidth : 0
    let expandedWidth = max(min(halfSpan * 2, max(heightBudget, minimumWidth)), 0)
    let center = CGPoint(x: centerX, y: (minY + maxY) / 2)
    let cornerRadii = RectangleCornerRadii(uniform: canvasContainerFloatingCornerRadius)
    // An open Duo is so low that a prompt would push the rotation ring to the screen's edge.
    let nearerEdge = min(center.y, context.size.height - center.y)
    let budgetWithPrompt = 2 * (nearerEdge - PhotoRotationDial.defaultBandWidth)
      - Self.promptHeight - canvasTopSpace - canvasMinSideInset
    return CanvasContainerMetrics(
      horizontalInset: centerX - context.safeArea.leading - expandedWidth / 2,
      topOffset: center.y - (min(expandedWidth, max(heightBudget, 0)) + canvasContainerChromeHeight) / 2,
      topContentInset: 0,
      // Grows out of the middle of the screen.
      collapsedFrame: CGRect(origin: center, size: .zero),
      cornerRadii: cornerRadii,
      contentCornerRadius: max(canvasContainerFloatingCornerRadius - canvasContainerContentPadding, 0),
      expandedWidth: expandedWidth,
      expandedCenterX: center.x,
      expandedCenterY: center.y,
      canvasHeightBudget: max(context.idiom == .pad ? heightBudget : budgetWithPrompt, 0)
    )
  }

  private func dockedCanvasContainer(in context: LayoutContext, panel: CGRect) -> CanvasContainerMetrics {
    // Fill the column so the container's corners stay concentric with the
    // separator's, however wide the column is; the only bound is the height
    // the column can show (the canvas is square, plus the chrome around it).
    let available = panel.width - canvasDockInset * 2
    let heightBudget = panel.height - context.safeArea.bottom - canvasDockInset * 2 - canvasContainerChromeHeight
    let expandedWidth = max(min(available, heightBudget), 0)
    // Concentric with the panel's leading corners: the same radius minus the
    // gap between them, floored where the panel is nearly square.
    let panelRadius = splitPanelCornerRadii(in: context).topLeading
    let cornerRadius = max(panelRadius - canvasDockInset, canvasDockMinCornerRadius)
    let cornerRadii = RectangleCornerRadii(uniform: cornerRadius)
    return CanvasContainerMetrics(
      horizontalInset: (panel.width - expandedWidth) / 2,
      topOffset: panel.minY + canvasDockInset,
      topContentInset: 0,
      collapsedFrame: context.cutout.concealingFrame,
      cornerRadii: cornerRadii,
      contentCornerRadius: max(cornerRadius - canvasContainerContentPadding, 0),
      expandedWidth: expandedWidth,
      expandedCenterX: panel.midX
    )
  }
}

extension EnvironmentValues {
  /// Frame of the entry panel in scene coordinates, published by the split so
  /// the floating canvas can dock inside it on a side-by-side layout. Nil
  /// while the panel is hidden or the split is stacked.
  @Entry var canvasDockFrame: CGRect? = nil
}

extension EnvironmentValues {
  @Entry var layoutSpec: LayoutSpec = LayoutSpec.resolve(.placeholder)
}
