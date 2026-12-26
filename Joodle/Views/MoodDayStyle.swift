//
//  MoodDayStyle.swift
//  Joodle
//

import SwiftUI

/// How mood view draws one day. The color only ever means mood, so the selected
/// day and today are marked by shape.
struct MoodDayStyle: Equatable {
  let mood: Mood?
  let isFuture: Bool
  /// If `true`, the day gets an outline.
  let isSelected: Bool
  /// If `true`, the day gets an underline.
  let isToday: Bool

  init(date: CalendarDate, today: CalendarDate, isSelected: Bool = false, moodsByDate: [String: Mood]) {
    self.isFuture = date > today
    self.mood = date > today ? nil : moodsByDate[date.dateString]
    self.isSelected = isSelected
    self.isToday = date == today
  }

  /// Make the style of a day shown on its own, `nil` in doodle view or without a day.
  init?(day: Date?, moodsByDate: [String: Mood]?) {
    guard let day, let moodsByDate else { return nil }
    self.init(date: .from(day), today: .from(Date()), moodsByDate: moodsByDate)
  }

  /// The mood's color, gray for a day without a mood, and faint for a future day.
  var color: Color {
    isFuture ? .textColor.opacity(0.15) : doodleColor
  }

  /// The color of a doodle shown on its own, where a future day is gray and not faint.
  var doodleColor: Color { Mood.color(of: mood) }

  /// The mood VoiceOver reads after the date, `nil` when the day cannot have one.
  var accessibilityValue: LocalizedStringResource? {
    isFuture ? nil : mood?.title ?? "No mood"
  }
}

/// The outline of the selected day and the underline of today, around a calendar cell.
struct MoodDayMarks: View {
  let style: MoodDayStyle
  let scale: CGFloat

  private var side: CGFloat { CalendarGridHelper.drawingSize * scale }

  var body: some View {
    ZStack(alignment: .bottom) {
      RoundedRectangle(cornerRadius: 12 * scale)
        .strokeBorder(Color.textColor, lineWidth: 1.5)
        .opacity(style.isSelected ? 1 : 0)
      Capsule()
        .fill(Color.textColor)
        .frame(width: 16, height: 2.5)
        .padding(.bottom, 3)
        .opacity(style.isToday ? 1 : 0)
    }
    .frame(width: side, height: side)
    .animation(.springFkingSatifying, value: scale)
    .allowsHitTesting(false)
  }
}
