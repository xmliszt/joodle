//
//  TodayMoodEntry.swift
//  Joodle
//

import WidgetKit

/// What the Today's Mood widget shows from a moment on.
struct TodayMoodEntry: TimelineEntry, PremiumWidgetEntry {
  var date: Date
  let mood: Mood?
  var hasPremiumAccess: Bool

  /// Return the entries from now into the next day, which starts without a mood.
  static func timeline(
    mood: Mood?, now: Date, midnight: Date, status: WidgetSubscriptionStatus
  ) -> [TodayMoodEntry] {
    let today = TodayMoodEntry(date: now, mood: mood, hasPremiumAccess: true)
    let tomorrow = TodayMoodEntry(date: midnight, mood: nil, hasPremiumAccess: true)
    return status.timeline(startingWith: today).filter { $0.date < midnight } + status.timeline(startingWith: tomorrow)
  }
}
