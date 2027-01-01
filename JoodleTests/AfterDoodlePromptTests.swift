//
//  AfterDoodlePromptTests.swift
//  JoodleTests
//

import Foundation
import SwiftData
import Testing

@testable import Joodle

struct AfterDoodlePromptTests {
  private let today = CalendarDate(year: 2026, month: 3, day: 14)

  private func makePrompt(
    day: CalendarDate? = nil, isFirstDoodle: Bool = true, asksMood: Bool = true, asksNote: Bool = true,
    hasMood: Bool = false, hasNote: Bool = false
  ) -> AfterDoodlePrompt? {
    AfterDoodlePrompt(
      day: day ?? today, today: today, isFirstDoodle: isFirstDoodle,
      settings: .init(asksMood: asksMood, asksNote: asksNote), hasMood: hasMood, hasNote: hasNote)
  }

  @Test(arguments: [(true, true), (true, false), (false, true)])
  func asksOnlyForTheSettingsThatAreOn(asksMood: Bool, asksNote: Bool) throws {
    let prompt = try #require(makePrompt(asksMood: asksMood, asksNote: asksNote))
    #expect(prompt.asksMood == asksMood)
    #expect(prompt.asksNote == asksNote)
  }

  @Test func noPopupWithBothSettingsOff() {
    #expect(makePrompt(asksMood: false, asksNote: false) == nil)
  }

  @Test func noPopupUnlessTheDoodleIsTheDaysFirst() {
    #expect(makePrompt(isFirstDoodle: false) == nil)
  }

  @Test(arguments: [(true, false), (false, true)])
  func skipsWhatTheDayAlreadyHas(hasMood: Bool, hasNote: Bool) throws {
    let prompt = try #require(makePrompt(hasMood: hasMood, hasNote: hasNote))
    #expect(prompt.asksMood == !hasMood)
    #expect(prompt.asksNote == !hasNote)
  }

  @Test func aFutureDayIsAskedOnlyForANote() throws {
    let tomorrow = CalendarDate(year: 2026, month: 3, day: 15)
    let prompt = try #require(makePrompt(day: tomorrow))
    #expect(!prompt.asksMood)
    #expect(prompt.asksNote)
  }

  // MARK: - Save

  private func makeContext() throws -> ModelContext {
    let config = ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
    return ModelContext(try ModelContainer(for: DayEntry.self, DayMood.self, configurations: config))
  }

  @Test(arguments: [true, false])
  func theNoteIsSavedOnlyIfTheMoodIs(moodIsRefused: Bool) throws {
    let context = try makeContext()
    let prompt = try #require(makePrompt())
    // A clock that is still on the day before makes the prompt's day a future one.
    let now = today.displayDate.addingTimeInterval(moodIsRefused ? -24 * 3600 : 0)
    var events: [AnalyticsManager.Event] = []
    #expect(prompt.save(mood: .good, note: "Sunny", entry: nil, in: context, now: now,
                        track: { events.append($0) }) == !moodIsRefused)
    #expect(events == (moodIsRefused ? [] : [.moodPicked]))
    #expect(try DayMood.current(on: today, in: context)?.mood == (moodIsRefused ? nil : .good))
    #expect(try DayEntry.records(on: today, in: context).map(\.body) == (moodIsRefused ? [] : ["Sunny"]))
  }

  @Test(arguments: [true, false])
  func bothAnswersAreSavedOnASecondTryAfterAFailedOne(dayHasEntry: Bool) throws {
    let context = try makeContext()
    let entry = dayHasEntry ? DayEntry(body: "", calendarDate: today, drawingData: Data("ink".utf8)) : nil
    if let entry { context.insert(entry) }
    try context.save()
    let prompt = try #require(makePrompt())
    let now = today.displayDate

    var events: [AnalyticsManager.Event] = []
    func track(_ event: AnalyticsManager.Event) { events.append(event) }
    #expect(!prompt.save(mood: .good, note: "Sunny", entry: entry, in: context, now: now, track: track) { _ in
      throw CocoaError(.fileWriteUnknown)
    })
    #expect(events.isEmpty)
    #expect(try DayMood.current(on: today, in: context) == nil)
    #expect(try DayEntry.records(on: today, in: context).map(\.body) == (dayHasEntry ? [""] : []))

    #expect(prompt.save(mood: .good, note: "Sunny", entry: entry, in: context, now: now, track: track))
    #expect(events == [.moodPicked])
    let stored = ModelContext(context.container)
    #expect(try DayMood.current(on: today, in: stored)?.mood == .good)
    #expect(try DayEntry.records(on: today, in: stored).map(\.body) == ["Sunny"])
  }

  @Test(arguments: [Mood.good, nil])
  func savingOnlyANoteDoesNotCountAMood(mood: Mood?) throws {
    let context = try makeContext()
    try DayMood.save(.good, on: today, in: context, now: today.displayDate)
    var events: [AnalyticsManager.Event] = []
    #expect(try #require(makePrompt()).save(
      mood: mood, note: "Sunny", entry: nil, in: context, now: today.displayDate, track: { events.append($0) }))
    #expect(events.isEmpty)
    #expect(try DayEntry.records(on: today, in: context).map(\.body) == ["Sunny"])
  }

  @Test func aNoteThatAnotherEntryOfTheDayAlreadyHasIsNotWrittenAgain() throws {
    let context = try makeContext()
    let doodle = DayEntry(body: "", calendarDate: today, drawingData: Data("ink".utf8))
    context.insert(doodle)
    context.insert(DayEntry(body: "Sunny", calendarDate: today))
    try context.save()
    var events: [AnalyticsManager.Event] = []
    #expect(try #require(makePrompt()).save(
      mood: .good, note: "Sunny", entry: doodle, in: context, now: today.displayDate, track: { events.append($0) }))
    #expect(events == [.moodPicked])
    let stored = ModelContext(context.container)
    #expect(try DayEntry.records(on: today, in: stored).map(\.body).sorted() == ["", "Sunny"])
    #expect(try DayMood.current(on: today, in: stored)?.mood == .good)
  }

  // MARK: - Setting

  /// Return the preferences of a launch with this stored note setting.
  private func launch(storedNoteSetting: Bool?, defaults: UserDefaults) -> UserPreferences {
    if let storedNoteSetting {
      defaults.set(storedNoteSetting, forKey: "prompt_for_notes_after_doodling")
    }
    return UserPreferences(defaults: defaults)
  }

  @Test(arguments: [(nil, true), (false, false)] as [(Bool?, Bool)])
  func theMoodSettingStartsAsTheNoteSettingWas(storedNoteSetting: Bool?, expected: Bool) throws {
    let suite = "AfterDoodlePromptTests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    #expect(launch(storedNoteSetting: storedNoteSetting, defaults: defaults).promptForMoodAfterDoodling == expected)
  }

  @Test func turningTheNoteSettingOffLaterLeavesTheMoodSettingOn() throws {
    let suite = "AfterDoodlePromptTests-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    launch(storedNoteSetting: true, defaults: defaults).promptForNotesAfterDoodling = false
    #expect(launch(storedNoteSetting: nil, defaults: defaults).promptForMoodAfterDoodling)
  }
}
