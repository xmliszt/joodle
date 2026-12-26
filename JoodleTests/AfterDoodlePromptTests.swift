//
//  AfterDoodlePromptTests.swift
//  JoodleTests
//

import Foundation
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
