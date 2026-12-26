//
//  DayHeaderButtonTests.swift
//  JoodleTests
//

import Testing

@testable import Joodle

struct DayHeaderButtonTests {
  private static let yesterday = CalendarDate(year: 2026, month: 3, day: 13)
  private static let today = CalendarDate(year: 2026, month: 3, day: 14)
  private static let tomorrow = CalendarDate(year: 2026, month: 3, day: 15)

  private static let inDoodleView: [(CalendarDate, Set<DayHeaderButton>)] = [
    (yesterday, [.sticker]), (today, [.reminder, .sticker]), (tomorrow, [.reminder, .sticker])
  ]
  private static let inMoodView: [(CalendarDate, Set<DayHeaderButton>)] = [
    (yesterday, [.mood]), (today, [.mood]), (tomorrow, [.reminder, .sticker])
  ]

  @Test(arguments: inDoodleView)
  func doodleViewHasNoMoodButton(day: CalendarDate, expected: Set<DayHeaderButton>) {
    #expect(DayHeaderButton.buttons(for: day, today: Self.today, inMoodView: false) == expected)
  }

  @Test(arguments: inMoodView)
  func moodViewReplacesReminderAndStickerExceptOnAFutureDay(day: CalendarDate, expected: Set<DayHeaderButton>) {
    #expect(DayHeaderButton.buttons(for: day, today: Self.today, inMoodView: true) == expected)
  }
}
