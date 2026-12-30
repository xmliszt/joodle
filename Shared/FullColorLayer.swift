//
//  FullColorLayer.swift
//  Joodle
//

import SwiftUI
import WidgetKit

/// Keeps the colors of its content on tinted and clear Home Screens, where only images can have more than one color.
struct FullColorLayer<Content: View>: View {
  let size: CGSize
  @ViewBuilder let content: Content

  @Environment(\.widgetRenderingMode) private var renderingMode
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.displayScale) private var displayScale

  var body: some View {
    if #available(iOS 18, *), renderingMode == .accented, let image = image() {
      Image(decorative: image, scale: displayScale).widgetAccentedRenderingMode(.fullColor)
    } else {
      sized
    }
  }

  private var sized: some View {
    content.frame(width: size.width, height: size.height)
  }

  private func image() -> CGImage? {
    let renderer = ImageRenderer(content: sized.environment(\.colorScheme, colorScheme))
    renderer.scale = displayScale
    return renderer.cgImage
  }
}

extension WidgetRenderingMode {
  /// If `true`, a mood is visible in its color, on tinted and clear Home Screens through `FullColorLayer`.
  var keepsMoodColors: Bool { self != .vibrant }
}
