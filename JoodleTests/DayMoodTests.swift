//
//  DayMoodTests.swift
//  JoodleTests
//

import Foundation
import SwiftData
import Testing

@testable import Joodle

struct DayMoodTests {
  private let day = CalendarDate(year: 2026, month: 3, day: 14)

  private func makeContext() throws -> ModelContext {
    let config = ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
    return ModelContext(try ModelContainer(for: DayEntry.self, DayMood.self, configurations: config))
  }

  private func noon(on date: CalendarDate) throws -> Date {
    try #require(Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: date.displayDate))
  }

  private func insert(
    _ moodRawValue: String, on date: CalendarDate? = nil, updatedAtSeconds: TimeInterval, in context: ModelContext
  ) throws {
    context.insert(DayMood(
      calendarDate: date ?? day, moodRawValue: moodRawValue,
      updatedAt: Date(timeIntervalSince1970: updatedAtSeconds)))
    try context.save()
  }

  /// Return the saved values, read through a new context.
  private func storedRawValues(in context: ModelContext) throws -> [String] {
    try ModelContext(context.container).fetch(FetchDescriptor<DayMood>()).map(\.moodRawValue).sorted()
  }

  // MARK: - Schema

  @Test func rawValuesMatchTheStoredOnes() {
    #expect(Mood.allCases.map(\.rawValue) == ["awful", "low", "okay", "good", "great"])
  }

  @Test func everyFieldHasADefaultAndNoneIsUniqueAsCloudKitRequires() throws {
    let entity = try #require(Schema([DayMood.self]).entities.first)
    #expect(entity.attributes.map(\.name).sorted() == ["dateString", "moodRawValue", "updatedAt"])
    #expect(entity.attributes.allSatisfy { $0.defaultValue != nil && !$0.isUnique })
  }

  // MARK: - Save

  @Test func savingAndClearingUpdateTheSameRecordAtAWholeSecond() throws {
    let context = try makeContext()
    let now = try noon(on: day)
    #expect(try DayMood.save(.good, on: day, in: context, now: now))
    #expect(try DayMood.save(.awful, on: day, in: context, now: now.addingTimeInterval(60.75)))
    #expect(try storedRawValues(in: context) == ["awful"])
    #expect(try DayMood.current(on: day, in: context)?.updatedAt == now.addingTimeInterval(60))
    #expect(try DayMood.save(nil, on: day, in: context, now: now.addingTimeInterval(120)))
    #expect(try storedRawValues(in: context) == [""])
  }

  @Test func refusesAMoodForAFutureDay() throws {
    let context = try makeContext()
    let dayBefore = try noon(on: CalendarDate(year: 2026, month: 3, day: 13))
    #expect(try DayMood.save(.good, on: day, in: context, now: dayBefore) == false)
    #expect(try storedRawValues(in: context).isEmpty)
  }

  @Test(arguments: [("good", 14, true), ("good", 13, false), ("", 14, false)])
  func aDayShowsAMoodOnlyWhenItIsSetAndNotInTheFuture(moodRawValue: String, todaysDay: Int, showsMood: Bool) throws {
    let context = try makeContext()
    try insert(moodRawValue, updatedAtSeconds: 100, in: context)
    let today = CalendarDate(year: 2026, month: 3, day: todaysDay)
    #expect(DayMood.showsMood(on: day, today: today, in: context) == showsMood)
  }

  @Test func savingNoMoodKeepsAnUnknownMood() throws {
    let context = try makeContext()
    try insert("ecstatic", updatedAtSeconds: 100, in: context)
    #expect(try DayMood.current(on: day, in: context)?.mood == nil)
    #expect(try DayMood.save(nil, on: day, in: context, now: noon(on: day)) == false)
    #expect(try storedRawValues(in: context) == ["ecstatic"])
  }

  @Test func aChangeOutranksARecordFromAFastClock() throws {
    let context = try makeContext()
    let now = try noon(on: day)
    let ahead = now.timeIntervalSince1970 + 3600
    try insert("low", updatedAtSeconds: ahead, in: context)
    try insert("great", updatedAtSeconds: ahead, in: context)
    try DayMood.save(.awful, on: day, in: context, now: now)
    #expect(try DayMood.current(on: day, in: context)?.mood == .awful)
  }

  // MARK: - Several records for one date

  @Test(arguments: [
    // The newest wins, even when it is a cleared mood.
    (loser: (mood: "great", seconds: 100.0), winner: (mood: "", seconds: 200.0)),
    // At the same time the larger raw value wins, so a mood beats a cleared one.
    (loser: (mood: "", seconds: 100.0), winner: (mood: "good", seconds: 100.0)),
  ], [false, true])
  func theSameRecordCountsInEitherOrder(
    records: (loser: (mood: String, seconds: Double), winner: (mood: String, seconds: Double)), reversed: Bool
  ) {
    let moods = [records.loser, records.winner].map { moodRawValue, seconds in
      DayMood(calendarDate: day, moodRawValue: moodRawValue, updatedAt: Date(timeIntervalSince1970: seconds))
    }
    let stored = reversed ? moods.reversed() : moods
    #expect(DayMood.newestByDate(stored)["2026-03-14"]?.moodRawValue == records.winner.mood)
    #expect(DayMood.moodsByDate(stored)["2026-03-14"] == Mood(rawValue: records.winner.mood))
  }

  @Test func cleanupDeletesOnlyReplacedRecords() throws {
    let context = try makeContext()
    try insert("okay", updatedAtSeconds: 50, in: context)
    // Identical records stay, so two devices cannot each delete the other's copy.
    try insert("good", updatedAtSeconds: 100, in: context)
    try insert("good", updatedAtSeconds: 100, in: context)
    try insert("low", on: CalendarDate(year: 2026, month: 3, day: 15), updatedAtSeconds: 50, in: context)
    #expect(try DayMood.deleteReplacedRecords(in: context) == 1)
    #expect(try storedRawValues(in: context) == ["good", "good", "low"])
  }

  // MARK: - Year menu

  @Test func yearMenuStartsAtTheFirstEntryOrKnownMood() throws {
    let context = try makeContext()
    context.insert(DayEntry(body: "note", calendarDate: CalendarDate(year: 2025, month: 1, day: 1)))
    #expect(try YearSelectorView.earliestYear(in: context) == 2025)

    try insert("low", on: CalendarDate(year: 2024, month: 1, day: 1), updatedAtSeconds: 100, in: context)
    let clearedDay = CalendarDate(year: 2022, month: 1, day: 1)
    try insert("good", on: clearedDay, updatedAtSeconds: 100, in: context)
    try insert("", on: clearedDay, updatedAtSeconds: 200, in: context)
    try insert("ecstatic", on: CalendarDate(year: 2021, month: 1, day: 1), updatedAtSeconds: 100, in: context)
    #expect(try YearSelectorView.earliestYear(in: context) == 2024)
  }
}
