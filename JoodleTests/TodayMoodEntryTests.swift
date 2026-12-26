//
//  TodayMoodEntryTests.swift
//  JoodleTests
//

import Foundation
import Testing

@testable import Joodle

struct TodayMoodEntryTests {
  private let now = Date(timeIntervalSinceReferenceDate: 0)
  private let midnight = Date(timeIntervalSinceReferenceDate: 3600)

  private func timeline(accessEnd: Date) -> [TodayMoodEntry] {
    TodayMoodEntry.timeline(
      mood: .good, now: now, midnight: midnight,
      status: WidgetSubscriptionStatus(hasPremiumAccess: true, expirationDate: accessEnd))
  }

  @Test func theNextDayStartsWithoutAMood() {
    let entries = timeline(accessEnd: .distantFuture)
    #expect(entries.map(\.date) == [now, midnight])
    #expect(entries.map(\.mood) == [.good, nil])
    #expect(entries.map(\.hasPremiumAccess) == [true, true])
  }

  @Test(arguments: [
    (accessEnd: 60, dates: [0, 60, 3600], access: [true, false, false]),
    (accessEnd: 3600, dates: [0, 3600], access: [true, false]),
    (accessEnd: 3660, dates: [0, 3600, 3660], access: [true, true, false]),
  ] as [(accessEnd: TimeInterval, dates: [TimeInterval], access: [Bool])])
  func theWidgetLocksWhenProEnds(accessEnd: TimeInterval, dates: [TimeInterval], access: [Bool]) {
    let entries = timeline(accessEnd: now.addingTimeInterval(accessEnd))
    #expect(entries.map(\.date) == dates.map(now.addingTimeInterval))
    #expect(entries.map(\.hasPremiumAccess) == access)
  }
}
