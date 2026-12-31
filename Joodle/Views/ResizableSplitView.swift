//
//  ResizableSplitView.swift
//  Joodle
//
//  Created by Li Yuxuan on 16/8/25.
//

import SwiftUI

/// Two panels with a draggable handle between them. The split runs along
/// `LayoutSpec.splitAxis`: stacked (grid above the entry panel) on phones,
/// side by side (grid leading, entry panel trailing) on wide shapes, where
/// `LayoutSpec.splitIsResizable` fixes the columns and drops the handle. The
/// `top` / `bottom` labels name the panels' roles, not their placement.
struct ResizableSplitView<Top: View, Bottom: View, Seam: View>: View {
  @State private var splitPosition: CGFloat = 1.0
  @State private var isSnapping: Bool = false
  @State private var hasShownBottomView: Bool = false
  @State private var isDraggable: Bool = true
  /// Temporary drag offset tracked by the gesture system; resets to 0 when drag ends.
  /// Using @GestureState avoids the feedback loop where updating @State during drag
  /// causes the handle to re-layout and jitter under the user's finger.
  @GestureState private var dragOffset: CGFloat = 0

  @Environment(\.layoutContext) private var layoutContext
  @Environment(\.layoutSpec) private var layoutSpec

  let topView: Top
  let bottomView: Bottom
  let hasBottomView: Bool
  /// Shows between the two panels.
  let seam: Seam
  let onBottomDismissed: (() -> Void)?
  /// Called with the grid panel's size whenever a split animation settles or
  /// the container resizes.
  let onPrimarySizeChange: ((CGSize) -> Void)?
  let tutorialMode: Bool
  let allowHandleDrag: Bool

  init(
    @ViewBuilder top: () -> Top,
    @ViewBuilder bottom: () -> Bottom,
    hasBottomView: Bool,
    @ViewBuilder seam: () -> Seam = { Color.appAccent },
    onBottomDismissed: (() -> Void)? = nil,
    onPrimarySizeChange: ((CGSize) -> Void)? = nil,
    tutorialMode: Bool = false,
    allowHandleDrag: Bool? = nil
  ) {
    self.topView = top()
    self.bottomView = bottom()
    self.hasBottomView = hasBottomView
    self.seam = seam()
    self.onBottomDismissed = onBottomDismissed
    self.onPrimarySizeChange = onPrimarySizeChange
    self.tutorialMode = tutorialMode
    // If allowHandleDrag is not specified, default to !tutorialMode (disabled in tutorial mode)
    self.allowHandleDrag = allowHandleDrag ?? !tutorialMode
  }

  private var handleThickness: CGFloat { layoutSpec.splitHandleThickness }
  /// The furthest the grid panel can shrink
  @State private var MIN_SPLIT_POSITION: CGFloat = 0.0
  /// The furthest the grid panel can grow
  @State private var MAX_SPLIT_POSITION: CGFloat = 1.0
  private var axis: Axis { layoutSpec.splitAxis }

  /// Panel corners stay a little smaller than the device corners they echo, so
  /// they read as concentric, and on a screen with asymmetric corners (iPhone
  /// Duo cover) each side follows its own. `ScreenHardware` floors flat
  /// displays, so these stay positive.
  private var panelRadii: RectangleCornerRadii {
    layoutSpec.splitPanelCornerRadii(in: layoutContext)
  }

  var body: some View {
    GeometryReader { _geometry in
      // The two panels share what the handle leaves; distributing the full
      // extent pushed the second panel past the edge by the handle's thickness.
      let full = axis == .vertical ? _geometry.size.height : _geometry.size.width
      let primaryExtent = gridExtent(full: full, dragOffset: dragOffset)
      let secondaryExtent = max(full - handleThickness - primaryExtent, 0)
      let primarySize = panelSize(extent: primaryExtent, in: _geometry.size)
      let secondarySize = panelSize(extent: secondaryExtent, in: _geometry.size)
      let layout = axis == .vertical
        ? AnyLayout(VStackLayout(spacing: 0))
        : AnyLayout(HStackLayout(spacing: 0))

      ZStack {
        // Shows through the handle gap between the two panels.
        seam
          .frame(maxWidth: .infinity, maxHeight: .infinity)

        layout {
          // Grid panel
          topView
            .frame(width: primarySize.width, height: primarySize.height, alignment: .topLeading)
            .clipShape(primaryClipShape(secondaryExtent: secondaryExtent))

          if layoutSpec.splitIsResizable {
            resizeHandle(full: full, containerSize: _geometry.size)
          } else {
            Color.clear
              .frame(
                width: axis == .horizontal ? handleThickness : nil,
                height: axis == .vertical ? handleThickness : nil)
          }

          // Entry panel - clipped along its edge facing the grid
          bottomView
            .frame(width: secondarySize.width, height: secondarySize.height, alignment: .topLeading)
            .clipShape(secondaryClipShape)
            // Published so the floating canvas can dock inside this panel on
            // a side-by-side split. Nil while the panel is collapsed away, and
            // on a stacked split, where it would change with every frame of a pull.
            .background(
              GeometryReader { proxy in
                Color.clear.preference(
                  key: SplitEntryPanelFramePreferenceKey.self,
                  value: axis == .horizontal && hasBottomView && secondaryExtent > 0
                    ? proxy.frame(in: .named(LayoutSceneSpace.name)) : nil)
              }
            )
        }
      }
      .coordinateSpace(name: "splitContainer")
      .transaction { transaction in
        transaction.animation = dragOffset != 0 ? nil : transaction.animation
      }
      // A change of split axis (fold, rotation) slides both panels to their new
      // places instead of rebuilding them, on the spec's transition spring.
      .animation(layoutSpec.transitionAnimation, value: axis)
      .onAppear {
        // When appeared, update splitPosition:
        // If we don't have bottomView, then show full topView
        // Otherwise, default at halfway position
        withAnimation(.springFkingSatifying) {
          splitPosition = hasBottomView ? layoutSpec.splitDefaultPosition : 1.0
        } completion: {
          hasShownBottomView = hasBottomView
          reportPrimarySize(in: _geometry.size)
        }
      }
      .onChange(of: _geometry.size) { _, newValue in
        guard dragOffset == 0 else { return }
        reportPrimarySize(in: newValue)
      }
      .onChange(of: axis) { _, _ in
        guard dragOffset == 0 else { return }
        reportPrimarySize(in: _geometry.size)
      }
      .onChange(of: hasBottomView) { _, newValue in
        guard dragOffset == 0 else { return }
        withAnimation(.springFkingSatifying) {
          splitPosition = newValue ? layoutSpec.splitDefaultPosition : 1.0
        } completion: {
          hasShownBottomView = newValue
          reportPrimarySize(in: _geometry.size)
        }
      }
    }
  }

  // MARK: - Handle

  /// Return the bar between the panels that drags to resize the split and
  /// double-taps to jump to today.
  private func resizeHandle(full: CGFloat, containerSize: CGSize) -> some View {
    Rectangle()
      .fill(.clear)
    // Still make the rectangle interactive while keeping background clear
      .contentShape(Rectangle())
      .frame(
        width: axis == .horizontal ? handleThickness : nil,
        height: axis == .vertical ? handleThickness : nil)
      .overlay(
        RoundedRectangle(cornerRadius: 2)
          .fill(.appSurface.opacity(0.7))
          .frame(
            width: axis == .vertical ? 60 : 4,
            height: axis == .vertical ? 4 : 60)
          .tutorialHighlightAnchor(.centerHandle, cornerRadius: 2)
      )
    // Double-tap to navigate to today's date entry
      .onTapGesture(count: 2) {
        if tutorialMode {
          // In tutorial mode, only notify tutorial system
          NotificationCenter.default.post(
            name: .tutorialDoubleTapCompleted,
            object: nil
          )
        } else {
          // In normal mode, navigate to today's date
          let today = Date()
          NotificationCenter.default.post(
            name: .navigateToDateFromShortcut,
            object: nil,
            userInfo: ["date": today]
          )
        }
      }
    // Drag gesture handling for resize handle area
      .simultaneousGesture(
        (!isDraggable || !allowHandleDrag)
        ? nil
        : DragGesture(minimumDistance: 0, coordinateSpace: .named("splitContainer"))
          .updating($dragOffset) { value, state, transaction in
            state = axis == .vertical ? value.translation.height : value.translation.width
            transaction.animation = nil
          }
          .onEnded { value in
            let translation = axis == .vertical ? value.translation.height : value.translation.width
            let movement = translation / full
            let finalPos = clamp(
              value: splitPosition + movement,
              min: MIN_SPLIT_POSITION,
              max: MAX_SPLIT_POSITION
            )
            snapToPosition(finalPos, containerSize: containerSize)
          }
      )
  }

  // MARK: - Geometry

  private func panelSize(extent: CGFloat, in container: CGSize) -> CGSize {
    axis == .vertical
      ? CGSize(width: container.width, height: extent)
      : CGSize(width: extent, height: container.height)
  }

  /// Return the grid panel's extent along the split axis of a container `full`
  /// long: fixed on a split that doesn't resize, else the committed position
  /// plus the live drag. At position 1 the grid fills `full` and pushes the
  /// handle past the edge.
  private func gridExtent(full: CGFloat, dragOffset: CGFloat = 0) -> CGFloat {
    guard layoutSpec.splitIsResizable else {
      return layoutSpec.fixedSplitGridWidth(sharedWidth: max(full - handleThickness, 0), in: layoutContext)
    }
    guard full > 0 else { return 0 }
    let fraction = clamp(
      value: splitPosition + (dragOffset / full),
      min: MIN_SPLIT_POSITION,
      max: MAX_SPLIT_POSITION
    )
    return full * fraction
  }

  private func reportPrimarySize(in container: CGSize) {
    let full = axis == .vertical ? container.height : container.width
    onPrimarySizeChange?(panelSize(extent: gridExtent(full: full), in: container))
  }

  /// Round the grid panel's edge facing the entry panel only while the entry
  /// panel is showing. As the grid reaches full screen (secondaryExtent -> 0)
  /// the radius collapses to 0 so the device's hardware corner mask does the
  /// rounding, instead of self-carving a notch that reveals the seam color behind.
  private func primaryClipShape(secondaryExtent: CGFloat) -> UnevenRoundedRectangle {
    let radii = panelRadii
    switch axis {
    case .vertical:
      return UnevenRoundedRectangle(
        bottomLeadingRadius: min(radii.bottomLeading, secondaryExtent),
        bottomTrailingRadius: min(radii.bottomTrailing, secondaryExtent),
        style: .continuous)
    case .horizontal:
      return UnevenRoundedRectangle(
        bottomTrailingRadius: min(radii.bottomTrailing, secondaryExtent),
        topTrailingRadius: min(radii.topTrailing, secondaryExtent),
        style: .continuous)
    }
  }

  private var secondaryClipShape: UnevenRoundedRectangle {
    let radii = panelRadii
    switch axis {
    case .vertical:
      // Echoes the device's bottom corners: the panel sits over the lower half.
      return UnevenRoundedRectangle(
        topLeadingRadius: radii.bottomLeading,
        topTrailingRadius: radii.bottomTrailing,
        style: .continuous)
    case .horizontal:
      return UnevenRoundedRectangle(
        topLeadingRadius: radii.topLeading,
        bottomLeadingRadius: radii.bottomLeading,
        style: .continuous)
    }
  }

  /// Commits the dragged position and snaps to the nearest snap point with animation
  private func snapToPosition(_ position: CGFloat, containerSize: CGSize) {
    // Immediately commit the dragged position so there's no visual jump
    // when @GestureState resets dragOffset to 0
    splitPosition = position

    // Find the closest snap position
    let result: (minDiff: CGFloat, closestValue: CGFloat?) = layoutSpec.splitSnapPositions.reduce(
      (minDiff: .infinity, closestValue: nil)
    ) { acc, value in
      let diff = abs(value - position)
      if diff < acc.minDiff {
        return (minDiff: diff, closestValue: value)
      }
      return acc
    }

    guard let closestPosition = result.closestValue else { return }
    isSnapping = true
    withAnimation(.springFkingSatifying) {
      if position >= layoutSpec.splitDismissPosition {
        splitPosition = 1.0
      } else {
        splitPosition = closestPosition
      }
    } completion: {
      reportPrimarySize(in: containerSize)
      DispatchQueue.main.async {
        isSnapping = false
        if splitPosition == 1.0 {
          self.onBottomDismissed?()
        }
      }
    }
  }
}

/// Global frame of the entry panel while it is showing in a side-by-side split; nil otherwise.
struct SplitEntryPanelFramePreferenceKey: PreferenceKey {
  static var defaultValue: CGRect? = nil
  static func reduce(value: inout CGRect?, nextValue: () -> CGRect?) {
    if let next = nextValue() { value = next }
  }
}

#Preview("Stacked") {
  ResizableSplitView(
    top: { Color.white },
    bottom: { Color.white },
    hasBottomView: true
  ).ignoresSafeArea(.container)
}
