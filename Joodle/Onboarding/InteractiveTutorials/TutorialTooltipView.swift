//
//  TutorialTooltipView.swift
//  Joodle
//
//  Tooltip component for tutorial steps.
//

import SwiftUI

// MARK: - Tutorial Tooltip View

struct TutorialTooltipView: View {
    /// Room for a hint of three lines, kept even where the bubble then covers part of its target.
    private static let minimumHeight: CGFloat = 96

    let tooltip: TutorialTooltip
    let highlightFrame: CGRect?
    let bounds: CGRect
    var onSkip: (() -> Void)? = nil

    @State private var messageHeight: CGFloat = 0

    var body: some View {
        let buttonSpace: CGFloat = onSkip == nil ? 0 : 52
        let frame = Self.placement(
            in: bounds, target: highlightFrame, position: tooltip.position,
            size: CGSize(width: tooltip.maxWidth + buttonSpace, height: max(44, messageHeight))
        )

        HStack(spacing: 8) {
            ScrollView {
                Text(tooltip.message)
                    .font(.appBody())
                    .foregroundColor(.appAccentContrast)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity)
                    .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { messageHeight = $0 }
            }
            .id(tooltip.message.key)
            .scrollBounceBehavior(.basedOnSize)
            .background(Color.appAccent)
            .clipShape(RoundedRectangle(cornerRadius: 16))
            .shadow(color: .black.opacity(0.15), radius: 12, x: 0, y: 4)

            if let onSkip {
                TooltipSkipButton(action: onSkip)
            }
        }
        .frame(width: frame.width, height: frame.height)
        .position(x: frame.midX, y: frame.midY)
    }

    static func placement(in bounds: CGRect, target: CGRect?, position: TooltipPosition, size: CGSize) -> CGRect {
        let area = bounds.insetBy(dx: 12, dy: 12)
        let width = min(size.width, area.width)
        let height = min(size.height, area.height)
        let anchor = target ?? CGRect(origin: CGPoint(x: area.midX, y: area.midY), size: .zero)
        let x = min(max(anchor.midX - width / 2, area.minX), area.maxX - width)
        let y = min(max(anchor.midY - height / 2, area.minY), area.maxY - height)
        guard target != nil else { return CGRect(x: x, y: y, width: width, height: height) }

        let gap = anchor.insetBy(dx: -16, dy: -16)
        let above = gap.minY - area.minY
        let below = area.maxY - gap.maxY
        let left = gap.minX - area.minX
        let right = area.maxX - gap.maxX
        if (position == .leading && left >= width) || (position == .trailing && right >= width)
            || (max(above, below) < height && max(left, right) >= width) {
            let useLeft = left >= width && (position == .leading || right < width)
            let sideX = useLeft ? gap.minX - width : gap.maxX
            return CGRect(x: min(max(sideX, area.minX), area.maxX - width), y: y, width: width, height: height)
        }

        let useAbove = (position == .above && above >= height)
            || ((position != .below || below < height) && above > below)
        let available = max(minimumHeight, useAbove ? above : below)
        let fittedHeight = min(height, available)
        let top = useAbove ? gap.minY - fittedHeight : gap.maxY
        return CGRect(x: x, y: min(max(top, area.minY), area.maxY - fittedHeight),
                      width: width, height: fittedHeight)
    }
}

// MARK: - Tooltip Skip Button

/// Small pill button rendered beside the tooltip bubble. Lets the user advance
/// past the current step without performing the real interaction.
struct TooltipSkipButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "chevron.right.dotted.chevron.right")
                .font(.appCaption(weight: .bold))
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .foregroundColor(.appAccentContrast)
                .frame(width: 44, height: 44)
                .background(Circle().fill(Color.appAccent))
        }
        .accessibilityLabel(Text("Next"))
        .shadow(color: .black.opacity(0.15), radius: 8, x: 0, y: 2)
    }
}

// MARK: - Previews

#Preview("Tooltip - Below") {
    ZStack {
        Color.backgroundColor.ignoresSafeArea()

        // Mock highlight target
        Circle()
            .fill(Color.appAccent)
            .frame(width: 50, height: 50)
            .position(x: 196, y: 200)

        TutorialTooltipView(
            tooltip: TutorialTooltip(
                message: "Tap and hold on your Joodle, then drag to browse",
                position: .below
            ),
            highlightFrame: CGRect(x: 171, y: 175, width: 50, height: 50),
            bounds: CGRect(x: 0, y: 0, width: 393, height: 852)
        )
    }
}

#Preview("Tooltip - Above") {
    ZStack {
        Color.backgroundColor.ignoresSafeArea()

        // Mock highlight target
        Circle()
            .fill(Color.appAccent)
            .frame(width: 50, height: 50)
            .position(x: 196, y: 600)

        TutorialTooltipView(
            tooltip: TutorialTooltip(
                message: "Tap to set an anniversary alarm for this future date",
                position: .above
            ),
            highlightFrame: CGRect(x: 171, y: 575, width: 50, height: 50),
            bounds: CGRect(x: 0, y: 0, width: 393, height: 852)
        )
    }
}

#Preview("Tooltip - Auto (Near Top)") {
    ZStack {
        Color.backgroundColor.ignoresSafeArea()

        Circle()
            .fill(Color.appAccent)
            .frame(width: 50, height: 50)
            .position(x: 196, y: 100)

        TutorialTooltipView(
            tooltip: TutorialTooltip(
                message: "Auto-positioned tooltip (should appear below)",
                position: .auto
            ),
            highlightFrame: CGRect(x: 171, y: 75, width: 50, height: 50),
            bounds: CGRect(x: 0, y: 0, width: 393, height: 852)
        )
    }
}

#Preview("Tooltip - Auto (Near Bottom)") {
    ZStack {
        Color.backgroundColor.ignoresSafeArea()

        Circle()
            .fill(Color.appAccent)
            .frame(width: 50, height: 50)
            .position(x: 196, y: 750)

        TutorialTooltipView(
            tooltip: TutorialTooltip(
                message: "Auto-positioned tooltip (should appear above)",
                position: .auto
            ),
            highlightFrame: CGRect(x: 171, y: 725, width: 50, height: 50),
            bounds: CGRect(x: 0, y: 0, width: 393, height: 852)
        )
    }
}

#Preview("Tooltip - Edge Clamping") {
    ZStack {
        Color.backgroundColor.ignoresSafeArea()

        // Target near left edge
        Circle()
            .fill(Color.appAccent)
            .frame(width: 44, height: 44)
            .position(x: 30, y: 400)

        TutorialTooltipView(
            tooltip: TutorialTooltip(
                message: "This tooltip should not go off the left edge of the screen",
                position: .below
            ),
            highlightFrame: CGRect(x: 8, y: 378, width: 44, height: 44),
            bounds: CGRect(x: 0, y: 0, width: 393, height: 852)
        )
    }
}

#Preview("Tooltip Skip Button") {
    VStack(spacing: 40) {
      TooltipSkipButton {
        // Do nothing
      }
    }
    .padding()
}
