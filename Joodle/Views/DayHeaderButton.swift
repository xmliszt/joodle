//
//  DayHeaderButton.swift
//  Joodle
//

/// A button of the day header that depends on the day and the calendar's view.
enum DayHeaderButton {
  case reminder, sticker, mood

  /// Return the buttons a day has. Mood view replaces Reminder and Sticker with
  /// the mood button, except on a future day, which cannot have a mood.
  static func buttons(for day: CalendarDate, today: CalendarDate = .today(), inMoodView: Bool) -> Set<DayHeaderButton> {
    if inMoodView && day <= today { return [.mood] }
    return day < today ? [.sticker] : [.reminder, .sticker]
  }
}
