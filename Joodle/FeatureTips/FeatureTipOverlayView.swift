//
//  FeatureTipOverlayView.swift
//  Joodle
//
//  Floating, hit-test-transparent overlay that renders the active feature tip:
//  a bubble pointing at the target control. Controls underneath stay interactive,
//  but a tap on the bubble cannot close the canvas.
//  Positioning is derived from the anchor frame
//  published by `FeatureTipManager`; when a scoped tip's target is off-screen,
//  the bubble clamps to the published `fallbackEdge` and points toward it.
//

import SwiftUI

struct FeatureTipReservedArea: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = nextValue() ?? value
    }
}

private struct BubbleFrame: PreferenceKey {
    static let defaultValue = CGRect.null

    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        value = nextValue()
    }
}

struct FeatureTipOverlayView: View {
    var reservedArea: Anchor<CGRect>? = nil
    @ObservedObject private var manager = FeatureTipManager.shared
    @Environment(\.layoutContext) private var layoutContext

    /// Cached top safe-area inset. Only changes on rotation, so we capture it
    /// when the overlay size changes instead of walking the window list on every
    /// (per-scroll-frame) render.
    @State private var topInset: CGFloat = 0

    var body: some View {
        GeometryReader { geo in
            if let tip = manager.activeTip, let target = resolvedTarget(tip: tip, screenSize: geo.size) {
                FeatureTipBubble(
                    message: tip.message,
                    placement: FeatureTipPlacement(
                        tip: tip, target: target.frame, overlay: geo.frame(in: .global), context: layoutContext,
                        reservedFrame: reservedArea.map { geo[$0] })
                )
                .opacity(target.opacity)
                .transformPreference(BubbleFrame.self) { frame in
                    frame = Self.visibleFrame(frame, opacity: target.opacity)
                }
                .id(tip.id)
                .transition(.opacity.combined(with: .scale(scale: 0.8)))
            }
            // Report full-screen height so the manager can derive the fallback
            // edge from a last-known anchor frame, and refresh the cached inset.
            Color.clear
                .onAppear {
                    manager.setViewportHeight(geo.size.height)
                    topInset = Self.keyWindowTopInset
                }
                .onChange(of: geo.size.height) { _, newHeight in
                    manager.setViewportHeight(newHeight)
                    topInset = Self.keyWindowTopInset
                }
        }
        .onPreferenceChange(BubbleFrame.self) { frame in
            manager.bubbleFrame = frame
        }
        .onDisappear { manager.bubbleFrame = .null }
        .allowsHitTesting(false)
        .ignoresSafeArea()
        // Crisp, bouncy entry/exit.
        .animation(.spring(response: 0.3, dampingFraction: 0.55), value: manager.activeTip?.id)
    }

    static func visibleFrame(_ frame: CGRect, opacity: Double) -> CGRect {
        opacity > 0 ? frame : .null
    }

    /// Resolve the bubble's target frame and opacity for the current state, or
    /// `nil` when nothing should show.
    ///
    /// - On-screen target: follow the live frame, fading out as it nears the top
    ///   safe area (there's never a reason to point a fresh tip *upward*).
    /// - Off-screen below (`.bottom`): clamp flush to the bottom edge, fully
    ///   opaque, beak pointing down.
    /// - Off-screen above (`.top`): hide — the fade already took it to zero.
    private func resolvedTarget(tip: FeatureTip, screenSize: CGSize) -> (frame: CGRect, opacity: Double)? {
        // `.anchorVisible` tips (e.g. camera) only ever show against a live
        // frame, with no edge-clamp or scroll fade.
        guard case .scoped = tip.behavior else {
            return manager.activeFrame.map { ($0, 1) }
        }

        if let frame = manager.activeFrame {
            // A lazy List/grid can register the target's frame while the cell
            // still sits entirely below the fold. Chasing that off-screen frame
            // slides the bubble out of view (a flash-then-vanish); instead clamp
            // to the bottom edge — keeping the target's x so the beak stays
            // column-aligned — until its top actually enters the viewport.
            if frame.minY >= screenSize.height {
                return (Self.bottomEdgeFrame(screenSize: screenSize, pointingAtX: frame.midX), 1)
            }
            return (frame, topFadeOpacity(targetMinY: frame.minY))
        }
        switch manager.fallbackEdge {
        case .bottom:
            return (Self.bottomEdgeFrame(screenSize: screenSize), 1)
        case .top:
            return nil
        }
    }

    /// Fade the tip out as its target scrolls up into the top safe area: fully
    /// visible until ~10pt before the safe-area boundary, fully gone once the
    /// target has scrolled past the safe-area height.
    private func topFadeOpacity(targetMinY: CGFloat) -> Double {
        let fadeStart = topInset + 10  // opacity 1 at or below this y
        let fadeEnd: CGFloat = 0  // opacity 0 once scrolled past the safe area
        guard fadeStart > fadeEnd else { return targetMinY > fadeEnd ? 1 : 0 }
        let t = (targetMinY - fadeEnd) / (fadeStart - fadeEnd)
        return Double(min(max(t, 0), 1))
    }

    /// A zero-size frame parked just past the bottom edge, so the bubble math
    /// places the bubble just inside that edge with the beak pointing down.
    /// `pointingAtX` aims the beak at a known target column; it defaults to the
    /// horizontal center when the target's position isn't known yet.
    private static func bottomEdgeFrame(screenSize: CGSize, pointingAtX x: CGFloat? = nil) -> CGRect {
        CGRect(x: x ?? screenSize.width / 2, y: screenSize.height, width: 0, height: 0)
    }

    /// Top safe-area inset of the key window (the overlay ignores the safe area,
    /// so `GeometryReader` reports none).
    private static var keyWindowTopInset: CGFloat {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap { $0.windows }
            .first { $0.isKeyWindow }?
            .safeAreaInsets.top ?? 0
    }
}

// MARK: - Bubble

private struct FeatureTipBubble: View {
    let message: LocalizedStringResource
    let placement: FeatureTipPlacement

    @State private var bubbleSize: CGSize = .zero

    private let maxWidth: CGFloat = 240
    /// Points the beak is pushed back under the pill so the two read as one
    /// shape: butted edge-to-edge they leave a hairline antialiasing seam.
    private let beakOverlap: CGFloat = 1

    var body: some View {
        // Negative spacing tucks the beak's base under the pill so the seam
        // between two identically-filled shapes never shows.
        let placeBelow = placement.placesBelow(bubble: bubbleSize)
        VStack(spacing: -beakOverlap) {
            if placeBelow {
                beak(pointingUp: true)
            }

            Text(message)
                .font(.appBody())
                .foregroundColor(.appAccentContrast)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .frame(maxWidth: maxWidth)
                .background(
                    RoundedRectangle(cornerRadius: FeatureTipPlacement.cornerRadius)
                        .fill(Color.appAccent)
                )

            if !placeBelow {
                beak(pointingUp: false)
            }
        }
        .shadow(color: .black.opacity(0.18), radius: 12, x: 0, y: 4)
        .background(
            GeometryReader { geo in
                Color.clear
                    .preference(key: BubbleFrame.self, value: placement.fits(bubble: geo.size) ? geo.frame(in: .global) : .null)
                    .onAppear { bubbleSize = geo.size }
                    .onChange(of: geo.size) { _, newSize in bubbleSize = newSize }
            }
        )
        .position(placement.center(bubble: bubbleSize))
        .opacity(placement.fits(bubble: bubbleSize) ? 1 : 0)
    }

    private func beak(pointingUp: Bool) -> some View {
        BeakTriangle()
            .fill(Color.appAccent)
            .frame(width: FeatureTipPlacement.beakWidth, height: FeatureTipPlacement.beakHeight)
            .rotationEffect(.degrees(pointingUp ? 0 : 180))
            .offset(x: placement.beakOffsetX(bubble: bubbleSize))
    }
}

// MARK: - Beak Shape

/// Upward-pointing triangle; rotated 180° for downward beaks. Adapted from the
/// referenced tooltip gist.
private struct BeakTriangle: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))   // tip
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY)) // bottom-right
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY)) // bottom-left
        path.closeSubpath()
        return path
    }
}

// MARK: - Previews

#Preview("Feature Tip - Below target") {
    ZStack {
        Color.backgroundColor.ignoresSafeArea()
        Circle()
            .fill(Color.appAccent)
            .frame(width: 44, height: 44)
            .position(x: 340, y: 120)

        FeatureTipBubble(
            message: "Take a photo as reference",
            placement: FeatureTipPlacement(
                targetFrame: CGRect(x: 318, y: 98, width: 44, height: 44), targetInset: 0,
                overlaySize: CGSize(width: 393, height: 852), contentMinX: 0, contentMaxX: 393)
        )
    }
}

#Preview("Feature Tip - Screen-edge target") {
    // The zoom ruler: a tall target hugging the screen edge, so the beak is
    // pushed as far right as the pill's straight edge allows and the attach point
    // is inset past the ruler's empty flare.
    ZStack {
        Color.backgroundColor.ignoresSafeArea()
        RoundedRectangle(cornerRadius: 20)
            .fill(Color.black)
            .frame(width: 48, height: 275)
            .position(x: 369, y: 634)

        FeatureTipBubble(
            message: "Try dragging to zoom",
            placement: FeatureTipPlacement(
                targetFrame: CGRect(x: 345, y: 497, width: 48, height: 275), targetInset: 40,
                overlaySize: CGSize(width: 393, height: 852), contentMinX: 0, contentMaxX: 393)
        )
    }
}

#Preview("Feature Tip - Clamped to bottom edge") {
    ZStack {
        Color.backgroundColor.ignoresSafeArea()

        FeatureTipBubble(
            message: "Make your doodles wiggle",
            placement: FeatureTipPlacement(
                targetFrame: CGRect(x: 196, y: 852, width: 0, height: 0), targetInset: 0,
                overlaySize: CGSize(width: 393, height: 852), contentMinX: 0, contentMaxX: 393)
        )
    }
}
