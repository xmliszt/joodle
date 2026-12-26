//
//  DayMoodModel.swift
//  Joodle
//

import Foundation
import SwiftData

/// The mood of one calendar day, kept apart from `DayEntry` so that a day can
/// have a mood without a doodle or a note.
/// CloudKit needs a default on every field and allows no unique constraint, so
/// sync can leave several records for one date. Read them through `newestByDate`.
@Model
final class DayMood {
  /// The calendar day in "yyyy-MM-dd" format, as in `DayEntry.dateString`.
  var dateString: String = ""

  /// A `Mood` raw value, or an empty string once the mood is cleared. A cleared
  /// record stays so that an older record arriving through sync cannot bring
  /// the mood back.
  var moodRawValue: String = ""

  var updatedAt: Date = Date(timeIntervalSince1970: 0)

  init(calendarDate: CalendarDate, moodRawValue: String, updatedAt: Date) {
    self.dateString = calendarDate.dateString
    self.moodRawValue = moodRawValue
    self.updatedAt = updatedAt
  }

  /// Nil when the mood is cleared, or was written by a version that has moods
  /// this one does not know.
  var mood: Mood? {
    Mood(rawValue: moodRawValue)
  }
}

extension DayMood {
  /// Return whether this record replaces `other` for the same date. The
  /// tie-break uses only synced fields, so every device picks the same record.
  func replaces(_ other: DayMood) -> Bool {
    updatedAt == other.updatedAt ? moodRawValue > other.moodRawValue : updatedAt > other.updatedAt
  }

  /// Return the record that counts for each date.
  static func newestByDate(_ records: [DayMood]) -> [String: DayMood] {
    Dictionary(records.map { ($0.dateString, $0) }) { $1.replaces($0) ? $1 : $0 }
  }

  /// Return the mood of each date that has one.
  static func moodsByDate(_ records: [DayMood]) -> [String: Mood] {
    newestByDate(records).compactMapValues(\.mood)
  }

  static func current(on date: CalendarDate, in context: ModelContext) throws -> DayMood? {
    let key = date.dateString
    let records = try context.fetch(FetchDescriptor<DayMood>(predicate: #Predicate { $0.dateString == key }))
    return newestByDate(records)[key]
  }

  /// Return whether `date` shows a mood. A future day never does.
  static func showsMood(on date: CalendarDate, today: CalendarDate = .today(), in context: ModelContext) -> Bool {
    date <= today && (try? current(on: date, in: context))?.mood != nil
  }

  /// Set the mood of a day, or clear it with nil. A future day is refused.
  /// - Returns: Whether the stored mood changed.
  @discardableResult
  static func save(
    _ mood: Mood?, on date: CalendarDate, in context: ModelContext, now: Date = Date()
  ) throws -> Bool {
    guard date <= CalendarDate.from(now) else { return false }
    let record = try current(on: date, in: context)
    // Also leaves an unknown mood alone when it is shown, and saved, as no mood.
    guard record?.mood != mood else { return false }

    // Whole seconds, because sync can drop the smaller fraction and devices
    // would then disagree on which record is newest.
    let savedAt = Date(timeIntervalSince1970: now.timeIntervalSince1970.rounded(.down))
    let moodRawValue = mood?.rawValue ?? ""
    if let record {
      record.moodRawValue = moodRawValue
      // A record from a device with a fast clock must not outrank this change.
      record.updatedAt = max(savedAt, record.updatedAt.addingTimeInterval(1))
    } else {
      context.insert(DayMood(calendarDate: date, moodRawValue: moodRawValue, updatedAt: savedAt))
    }
    try context.save()
    return true
  }

  /// Delete every record that a newer one for the same date replaces. Identical
  /// records stay, because two devices could each delete the other's copy.
  /// - Returns: The number of deleted records.
  @discardableResult
  static func deleteReplacedRecords(in context: ModelContext) throws -> Int {
    let records = try context.fetch(FetchDescriptor<DayMood>())
    let newest = newestByDate(records)
    let replaced = records.filter { newest[$0.dateString]?.replaces($0) == true }
    replaced.forEach(context.delete)
    try context.save()
    return replaced.count
  }
}
