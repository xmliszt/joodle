//
//  AfterDoodlePrompt.swift
//  Joodle
//

import Foundation
import SwiftData

/// What the popup after a day's first doodle asks for.
struct AfterDoodlePrompt: Equatable {
  /// The Customization settings the popup follows.
  struct Settings {
    let asksMood: Bool
    let asksNote: Bool
  }

  let day: CalendarDate
  let asksMood: Bool
  let asksNote: Bool

  /// `nil` when there is nothing to ask: the doodle was not the day's first, both
  /// settings are off, or the day already has what they ask for. A future day
  /// cannot have a mood.
  init?(
    day: CalendarDate, today: CalendarDate = .today(), isFirstDoodle: Bool, settings: Settings,
    hasMood: Bool, hasNote: Bool
  ) {
    self.day = day
    asksMood = settings.asksMood && !hasMood && day <= today
    asksNote = settings.asksNote && !hasNote
    guard isFirstDoodle && (asksMood || asksNote) else { return nil }
  }

  /// Save the popup's answers to the day.
  /// - Returns: `false` if the mood could not be saved. The note is then not saved
  ///   either, so that the popup can stay open with both.
  @MainActor func save(mood: Mood?, note: String, entry: DayEntry?, in context: ModelContext, now: Date = Date()) -> Bool {
    if let mood, !DayMood.savePicked(mood, on: day, in: context.moodContext, now: now) { return false }
    _ = try? DayEntry.NoteDraft(date: day.displayDate, entry: entry, initialText: "").save(note, in: context)
    return true
  }
}
