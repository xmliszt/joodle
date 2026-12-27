import Foundation
import SwiftData
import SwiftUI

/// A day the mood sheet can open for, with its stored mood.
struct MoodSheetDay: Equatable {
  let day: CalendarDate
  let mood: Mood?

  /// `nil` for a future day, and when the stored mood cannot be read.
  init?(_ day: CalendarDate, today: CalendarDate = .today(), in context: ModelContext) {
    guard day <= today else { return nil }
    do { mood = try DayMood.current(on: day, in: context)?.mood } catch { return nil }
    self.day = day
  }

  /// Return whether tapping the day in mood view opens the sheet: only a past
  /// day without a mood does.
  static func opensOnTap(_ day: CalendarDate, today: CalendarDate = .today(), in context: ModelContext) -> Bool {
    day < today && (try? DayMood.hasMood(on: day, in: context)) == false
  }
}

extension DayMood {
  /// Return whether the day has a mood, including one written by a version that has
  /// moods this one does not know.
  static func hasMood(on day: CalendarDate, in context: ModelContext) throws -> Bool {
    try current(on: day, in: context)?.moodRawValue.isEmpty == false
  }

  /// Save a mood picked for a day, and undo the change if the store refuses it,
  /// so that a later save cannot write it after all.
  /// - Returns: Whether the day has this mood now.
  static func savePicked(_ mood: Mood?, on day: CalendarDate, in context: ModelContext, now: Date = Date()) -> Bool {
    do {
      let stored = try current(on: day, in: context)
      let before = stored.map { (moodRawValue: $0.moodRawValue, updatedAt: $0.updatedAt) }
      do {
        return try save(mood, on: day, in: context, now: now) || stored?.mood == mood
      } catch {
        if let stored, let before {
          stored.moodRawValue = before.moodRawValue
          stored.updatedAt = before.updatedAt
        } else if let added = try current(on: day, in: context) {
          context.delete(added)
        }
        return false
      }
    } catch {
      return false
    }
  }
}

extension View {
  /// Say that a picked mood was not saved.
  func moodSaveAlert(isPresented: Binding<Bool>) -> some View {
    alert("Couldn’t Save Mood", isPresented: isPresented) {
      Button("OK", role: .cancel) {}
    } message: {
      Text("This day’s mood wasn’t changed. Please try again.")
    }
  }
}
