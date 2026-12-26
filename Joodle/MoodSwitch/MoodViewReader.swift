//
//  MoodViewReader.swift
//  Joodle
//

import SwiftUI

/// Builds a part of the screen for the view the calendar is in. Redrawing the
/// whole screen takes longer than a frame, so only these parts redraw, and each
/// can wait a few frames for the others.
struct MoodViewReader<Content: View>: View {
  let calendarMoods: CalendarMoods?
  let delayFrames: Int
  /// The part, given each day's mood in mood view and `nil` in doodle view.
  @ViewBuilder let content: ([String: Mood]?) -> Content

  @State private var showsMoods = UserPreferences.shared.showsMoodView

  var body: some View {
    content(calendarMoods?.moodsByDate(showsMoods: showsMoods))
      .background { MoodViewFollower(showsMoods: $showsMoods, delayFrames: delayFrames) }
  }
}

/// Copies the setting after the delay. A view of its own, so that the setting
/// changing does not redraw the part before its turn.
private struct MoodViewFollower: View {
  @Environment(\.userPreferences) private var userPreferences
  @Binding var showsMoods: Bool
  let delayFrames: Int

  var body: some View {
    Color.clear.task(id: userPreferences.showsMoodView) {
      let target = userPreferences.showsMoodView
      try? await Task.sleep(for: .seconds(Double(delayFrames) / 60))
      guard !Task.isCancelled else { return }
      withAnimation(.springFkingSatifying) { showsMoods = target }
    }
  }
}

/// The moods behind mood view.
struct CalendarMoods {
  let allMoodsByDate: [String: Mood]
  /// If `true`, a doodle is being moved. That always shows doodle view, because
  /// it marks days with the accent color.
  let isMovingDrawing: Bool

  /// Return each day's mood in mood view, `nil` in doodle view.
  func moodsByDate(showsMoods: Bool) -> [String: Mood]? {
    showsMoods && !isMovingDrawing ? allMoodsByDate : nil
  }

  /// Return the day's mood color in mood view, the accent in doodle view.
  static func seamColor(for day: Date?, moodsByDate: [String: Mood]?) -> Color {
    guard let moodsByDate else { return .appAccent }
    return Mood.color(of: MoodDayStyle(day: day, moodsByDate: moodsByDate)?.mood)
  }
}
