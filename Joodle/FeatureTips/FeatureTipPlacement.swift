//
//  FeatureTipPlacement.swift
//  Joodle
//

import SwiftUI

/// Where a tip's bubble goes, in the coordinates of the overlay that draws it.
/// A bubble's size includes its beak.
struct FeatureTipPlacement {
    static let cornerRadius: CGFloat = 16
    static let beakWidth: CGFloat = 18
    static let beakHeight: CGFloat = 9
    /// Distance between the target's edge and the beak's tip.
    static let gap: CGFloat = 10
    /// Smallest distance between the bubble and the content's sides.
    static let edgePadding: CGFloat = 16
    /// Roughly half a UISwitch's width — used to aim the beak at the switch when
    /// the target is a whole toggle row rather than the control itself.
    private static let trailingInset: CGFloat = 26

    var targetFrame: CGRect
    var horizontalTarget: FeatureTipHorizontalTarget = .center
    /// Points the attach edge is pulled into the target — see `FeatureTip.targetInset`.
    var targetInset: CGFloat = 0
    var overlaySize: CGSize
    /// Sides the bubble stays between: those of the overlay, or the edge of the
    /// Duo's sensor bar where the overlay reaches under it.
    var contentMinX: CGFloat
    var contentMaxX: CGFloat
    /// If `true`, the bubble goes below the target wherever it fits there.
    var prefersBelow = false
    var reservedFrame: CGRect?

    /// The x the beak should point at within the target.
    private var pointX: CGFloat {
        switch horizontalTarget {
        case .center:   return targetFrame.midX
        case .trailing: return targetFrame.maxX - Self.trailingInset
        }
    }

    /// Return whether the bubble goes below the target: where there is more
    /// room, or by preference wherever it fits.
    func placesBelow(bubble: CGSize) -> Bool {
        let spaceAbove = targetFrame.minY
        let spaceBelow = overlaySize.height - targetFrame.maxY
        let below = spaceBelow >= spaceAbove || (prefersBelow && spaceBelow >= bubble.height)
        guard let reservedFrame else { return below }
        let frame = bubbleFrame(bubble, below: below)
        return frame.intersects(reservedFrame) ? !below : below
    }

    func fits(bubble: CGSize) -> Bool {
        guard let reservedFrame else { return true }
        let frame = bubbleFrame(bubble, below: placesBelow(bubble: bubble))
        return !frame.isEmpty && frame.minY >= Self.edgePadding &&
            frame.maxY <= overlaySize.height - Self.edgePadding && !frame.intersects(reservedFrame)
    }

    private func bubbleFrame(_ bubble: CGSize, below: Bool) -> CGRect {
        CGRect(x: centerX(bubble: bubble) - bubble.width / 2,
               y: centerY(bubble: bubble, below: below) - bubble.height / 2,
               width: bubble.width, height: bubble.height)
    }

    func center(bubble: CGSize) -> CGPoint {
        CGPoint(x: centerX(bubble: bubble), y: centerY(bubble: bubble, below: placesBelow(bubble: bubble)))
    }

    /// Return the beak's horizontal offset from the bubble center, so it keeps
    /// pointing at the target even when the bubble is clamped to a side. Bounded
    /// so the beak's whole base stays on the pill's straight edge — pushed into a
    /// rounded corner, the curve cuts away from the base and the beak reads as a
    /// detached triangle.
    func beakOffsetX(bubble: CGSize) -> CGFloat {
        let raw = pointX - centerX(bubble: bubble)
        let limit = max(0, bubble.width / 2 - Self.cornerRadius - Self.beakWidth / 2)
        return min(max(raw, -limit), limit)
    }

    private func centerX(bubble: CGSize) -> CGFloat {
        let minX = contentMinX + Self.edgePadding + bubble.width / 2
        let maxX = contentMaxX - Self.edgePadding - bubble.width / 2
        guard minX <= maxX else { return (contentMinX + contentMaxX) / 2 }
        return min(max(pointX, minX), maxX)
    }

    /// Return the bubble's center y, with the beak tip aimed at the target's near
    /// edge, pulled `targetInset` into the frame (never past its middle). When the
    /// target is past a screen edge, this sits the bubble flush against that edge —
    /// intentionally ignoring the safe area so it reads as "blocked by the edge".
    private func centerY(bubble: CGSize, below: Bool) -> CGFloat {
        let inset = min(max(targetInset, 0), targetFrame.height / 2)
        guard below else {
            return targetFrame.minY + inset - Self.gap - bubble.height / 2
        }
        let pointY = targetFrame.maxY - inset
        // Placed below by preference, the bubble can be short of room: it gives up its gap first.
        let room = overlaySize.height - Self.edgePadding - bubble.height - pointY
        let gap = prefersBelow ? min(max(room, 0), Self.gap) : Self.gap
        return pointY + gap + bubble.height / 2
    }
}

extension FeatureTipPlacement {
    /// Place `tip` at `target`. Both `target` and `overlay` are in global
    /// coordinates, because an overlay inside a sheet has its own origin.
    init(tip: FeatureTip, target: CGRect, overlay: CGRect, context: LayoutContext, reservedFrame: CGRect? = nil) {
        let left = LayoutSpec.sensorBarInset(context.safeArea.leading) - overlay.minX
        // `context` follows a rotation later than the overlay, so its size counts only beside a bar.
        let trailingBar = LayoutSpec.sensorBarInset(context.safeArea.trailing)
        let right = trailingBar > 0 ? context.size.width - trailingBar - overlay.minX : overlay.width
        self.init(
            targetFrame: target.offsetBy(dx: -overlay.minX, dy: -overlay.minY),
            horizontalTarget: tip.horizontalTarget,
            targetInset: tip.targetInset,
            overlaySize: overlay.size,
            contentMinX: max(left, 0),
            contentMaxX: min(right, overlay.width),
            prefersBelow: tip.keepsDateClear && LayoutSpec.resolve(context).controlsInSensorBar,
            reservedFrame: reservedFrame)
    }
}
