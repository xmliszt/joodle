//
//  MoodSheetDayTests.swift
//  JoodleTests
//

import Foundation
import SwiftData
import Testing

@testable import Joodle

struct MoodSheetDayTests {
  private let yesterday = CalendarDate(year: 2026, month: 3, day: 13)
  private let today = CalendarDate(year: 2026, month: 3, day: 14)
  private let tomorrow = CalendarDate(year: 2026, month: 3, day: 15)

  private func makeContext() throws -> ModelContext {
    let config = ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
    return ModelContext(try ModelContainer(for: DayEntry.self, DayMood.self, configurations: config))
  }

  /// Return a context whose saves fail, over a store that holds `moodRawValue` for today.
  private func makeReadOnlyContext(storing moodRawValue: String?) throws -> ModelContext {
    let url = FileManager.default.temporaryDirectory.appending(path: "MoodSheetDayTests-\(UUID().uuidString).store")
    let types = Schema([DayEntry.self, DayMood.self])
    let writable = ModelContext(try ModelContainer(
      for: types, configurations: ModelConfiguration(schema: types, url: url, cloudKitDatabase: .none)))
    if let moodRawValue {
      writable.insert(DayMood(calendarDate: today, moodRawValue: moodRawValue, updatedAt: noon))
    }
    try writable.save()
    return ModelContext(try ModelContainer(
      for: types,
      configurations: ModelConfiguration(schema: types, url: url, allowsSave: false, cloudKitDatabase: .none)))
  }

  private var noon: Date { today.displayDate.addingTimeInterval(12 * 3600) }

  // MARK: - Sheet

  @Test func theSheetOpensWithTheStoredMood() throws {
    let context = try makeContext()
    #expect(try #require(MoodSheetDay(today, today: today, in: context)).mood == nil)
    try DayMood.save(.low, on: today, in: context, now: noon)
    #expect(try #require(MoodSheetDay(today, today: today, in: context)).mood == .low)
  }

  @Test func theSheetNeverOpensForAFutureDay() throws {
    #expect(MoodSheetDay(tomorrow, today: today, in: try makeContext()) == nil)
  }

  @Test func onlyAPastDayWithoutAMoodOpensOnTap() throws {
    let context = try makeContext()
    #expect(MoodSheetDay.opensOnTap(yesterday, today: today, in: context))
    #expect(!MoodSheetDay.opensOnTap(today, today: today, in: context))
    try DayMood.save(.good, on: yesterday, in: context, now: noon)
    #expect(!MoodSheetDay.opensOnTap(yesterday, today: today, in: context))
  }

  // MARK: - Save

  @Test(arguments: [Mood.good, .great, nil])
  func onlyANewMoodIsCounted(pick: Mood?) throws {
    let context = try makeContext()
    try DayMood.save(.good, on: today, in: context, now: noon)
    var events: [AnalyticsManager.Event] = []
    #expect(DayMood.savePicked(pick, on: today, in: context, now: noon, track: { events.append($0) }))
    #expect(events == (pick == .great ? [.moodPicked] : []))
  }

  @Test(arguments: [nil, "low"])
  func aFailedSaveLeavesTheDayAsItWas(stored: String?) throws {
    let context = try makeReadOnlyContext(storing: stored)
    var events: [AnalyticsManager.Event] = []
    #expect(!DayMood.savePicked(.great, on: today, in: context, now: noon.addingTimeInterval(60),
                                track: { events.append($0) }))
    #expect(events.isEmpty)
    let record = try DayMood.current(on: today, in: context)
    #expect(record?.moodRawValue == stored)
    #expect(record?.updatedAt == stored.map { _ in noon })
  }

  // MARK: - Has a mood

  @Test(arguments: [("", false), ("ecstatic", true)])
  func aDayHasAMoodUnlessItIsCleared(moodRawValue: String, expected: Bool) throws {
    let context = try makeContext()
    #expect(try !DayMood.hasMood(on: today, in: context))
    context.insert(DayMood(calendarDate: today, moodRawValue: moodRawValue, updatedAt: noon))
    #expect(try DayMood.hasMood(on: today, in: context) == expected)
  }
}
