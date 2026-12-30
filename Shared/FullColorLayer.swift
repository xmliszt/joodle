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
  @Environment(\.calendarPart) private var calendarPart

  var body: some View {
    if calendarPart == .tone {
      Color.clear.frame(width: size.width, height: size.height)
    } else if #available(iOS 18, *), renderingMode == .accented, let image = image() {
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

/// Draws all `FullColorLayer`s of a calendar as one image, because one for each day
/// takes the widget close to its memory limit.
struct FullColorCalendar<Days: View>: View {
  let size: CGSize
  /// If `true`, the days have `FullColorLayer`s.
  let hasMoodColors: Bool
  @ViewBuilder let days: Days

  @Environment(\.widgetRenderingMode) private var renderingMode

  var body: some View {
    if hasMoodColors, renderingMode == .accented {
      days.environment(\.calendarPart, .tone)
        .overlay {
          FullColorLayer(size: size) { days.environment(\.calendarPart, .fullColor) }
        }
    } else {
      days
    }
  }
}

/// What the days of a `FullColorCalendar` draw.
enum CalendarPart { case all, tone, fullColor }

extension EnvironmentValues {
  @Entry var calendarPart = CalendarPart.all
}

extension View {
  /// Leave a view that takes the tone of the system out of the image of a `FullColorCalendar`.
  func inSystemTone() -> some View { modifier(SystemTone()) }
}

private struct SystemTone: ViewModifier {
  @Environment(\.calendarPart) private var calendarPart

  func body(content: Content) -> some View {
    content.opacity(calendarPart == .fullColor ? 0 : 1)
  }
}

extension WidgetRenderingMode {
  /// If `true`, a mood is visible in its color, on tinted and clear Home Screens through `FullColorLayer`.
  var keepsMoodColors: Bool { self != .vibrant }
}
