//
//  MoodDayView.swift
//  Joodle
//

import SwiftUI
import WidgetKit

/// One day of a calendar widget or share card that shows moods.
struct MoodDayView<Doodle: View>: View {
  let mark: WidgetMoods.Mark
  let date: Date
  let faceSide: CGFloat
  let dotSide: CGFloat
  /// If `true`, days with neither a mood nor a doodle to show get a dot.
  var showEmptyDots = false
  /// The day's doodle in the given color.
  @ViewBuilder let doodle: (Color) -> Doodle

  private var isHidden: Bool { mark.isEmptyDot && !showEmptyDots }

  var body: some View {
    content
      .opacity(isHidden ? 0 : 1)
      .accessibilityElement(children: .ignore)
      .accessibilityLabel(Text(date, format: .dateTime.month(.wide).day()))
      .accessibilityValue(mark.mood.map { Text($0.title) } ?? (date > Date() ? Text(verbatim: "") : Text("No mood")))
      .accessibilityHidden(mark == .futureDot || isHidden)
  }

  @ViewBuilder
  private var content: some View {
    switch mark {
    case .doodle(let mood):
      doodle(Mood.color(of: mood))
    case .face(let mood):
      DoodleCanvasView(
        paths: MoodFace.strokes(for: mood), size: faceSide, strokeColor: mood.color,
        strokeMultiplier: MoodFace.strokeMultiplier(side: faceSide), renderScale: 1
      )
      .widgetAccentable()
    case .dot(let mood?):
      FullColorLayer(size: CGSize(width: dotSide, height: dotSide)) { dot(mood.color) }
    case .dot(nil):
      dot(Mood.color(of: nil)).inSystemTone()
    case .futureDot:
      dot(Color.primary.opacity(DoodleDotStyle.future.opacity)).inSystemTone()
    }
  }

  private func dot(_ color: Color) -> some View {
    Circle()
      .fill(color)
      .frame(width: dotSide, height: dotSide)
  }
}
