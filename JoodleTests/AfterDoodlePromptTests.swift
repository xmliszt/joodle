//
//  AfterDoodlePromptTests.swift
//  JoodleTests
//

import Foundation
import SwiftData
import Testing

@testable import Joodle

@MainActor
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

  @Test(arguments: [true, false])
  func theNoteIsSavedOnlyIfTheMoodIs(moodIsRefused: Bool) throws {
    let config = ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
    let context = ModelContext(try ModelContainer(for: DayEntry.self, DayMood.self, configurations: config))
    let prompt = try #require(makePrompt())
    // A clock that is still on the day before makes the prompt's day a future one.
    let now = today.displayDate.addingTimeInterval(moodIsRefused ? -24 * 3600 : 0)
    #expect(prompt.save(mood: .good, note: "Sunny", entry: nil, in: context, now: now) == !moodIsRefused)
    #expect(try DayMood.current(on: today, in: context)?.mood == (moodIsRefused ? nil : .good))
    #expect(try DayEntry.records(on: today, in: context).map(\.body) == (moodIsRefused ? [] : ["Sunny"]))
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
