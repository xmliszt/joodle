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

  /// Save the popup's answers to the day, both or neither.
  /// - Returns: `false` if they could not be saved. The popup can then stay open
  ///   and try again.
  func save(
    mood: Mood?, note: String, entry: DayEntry?, in context: ModelContext, now: Date = Date(),
    track: (AnalyticsManager.Event) -> Void = { AnalyticsManager.shared.track($0) },
    commit: (ModelContext) throws -> Void = { try $0.save() }
  ) -> Bool {
    var undoMood: (() -> Void)?
    var notedEntry: DayEntry?
    do {
      if let mood {
        undoMood = try DayMood.set(mood, on: day, in: context, now: now)
        guard try DayMood.current(on: day, in: context)?.mood == mood else {
          undoMood?()
          return false
        }
      }
      notedEntry = try DayEntry.NoteDraft(date: day.displayDate, entry: entry, initialText: "").write(note, in: context)
      try commit(context)
      if undoMood != nil { track(.moodPicked) }
      return true
    } catch {
      undoMood?()
      if let notedEntry {
        notedEntry.body = ""
        if notedEntry.isEmpty { context.delete(notedEntry) }
      }
      return false
    }
  }
}
