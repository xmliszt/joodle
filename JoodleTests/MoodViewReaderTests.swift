//
//  MoodViewReaderTests.swift
//  JoodleTests
//

import SwiftUI
import Testing

@testable import Joodle

@MainActor
@Suite(.serialized)
struct MoodViewReaderTests {
  private static let size = CGSize(width: 402, height: 420)
  private let preferences = UserPreferences.shared
  private let showedMoodView = UserPreferences.shared.showsMoodView
  private let items = AppDataProvider(selectedYear: 2025).itemsInYear

  private var calendarMoods: CalendarMoods {
    CalendarMoods(
      allMoodsByDate: Dictionary(uniqueKeysWithValues: items.map { (CalendarDate.from($0.date).dateString, .great) }),
      isMovingDrawing: false)
  }

  private func close(_ host: HostedView) {
    host.close()
    preferences.showsMoodView = showedMoodView
  }

  private func grid(highlightedItemId: String? = nil, selectedItemId: String? = nil) throws -> HostedView {
    try HostedView(
      ScrollView {
        YearGridView(
          year: 2025, dotsSpacing: 46, horizontalPadding: 42, items: items, entries: [],
          highlightedItemId: highlightedItemId, selectedItemId: selectedItemId, isInMoveMode: false, moveSourceDateString: nil,
          calendarMoods: calendarMoods)
      }, size: Self.size)
  }

  /// Return whether the dot of each of the first full weeks is drawn in a mood color.
  private func weeksInMoodColor(_ grid: HostedView) throws -> [Bool] {
    let image = try grid.image()
    let step = CalendarGridHelper.dotSize + 46
    return try (1...5).map { row in
      let pixel = try image.pixel(
        atX: Int(42 + 3 * step + CalendarGridHelper.dotSize / 2), y: Int(CGFloat(row) * step + CalendarGridHelper.dotSize / 2))
      return Int(pixel[0]) > Int(pixel[2]) + 60
    }
  }

  /// Return the weeks once they all match, or as they are after 5 seconds.
  private func settledWeeks(_ grid: HostedView, showingMoods: Bool) async throws -> [Bool] {
    for _ in 0..<25 {
      try await Task.sleep(for: .milliseconds(200))
      if try !weeksInMoodColor(grid).contains(!showingMoods) { break }
    }
    return try weeksInMoodColor(grid)
  }

  @Test func everyWeekTakesItsMoodColorAfterTheSwitch() async throws {
    preferences.showsMoodView = false
    let grid = try grid()
    defer { close(grid) }
    #expect(try await settledWeeks(grid, showingMoods: false) == Array(repeating: false, count: 5))
    preferences.showsMoodView = true
    #expect(try await settledWeeks(grid, showingMoods: true) == Array(repeating: true, count: 5))
  }

  @Test func everyWeekEndsInDoodleViewAfterAQuickSwitchThereAndBack() async throws {
    preferences.showsMoodView = false
    let grid = try grid()
    defer { close(grid) }
    try await Task.sleep(for: .milliseconds(400))
    preferences.showsMoodView = true
    try await Task.sleep(for: .milliseconds(20))
    preferences.showsMoodView = false
    try await Task.sleep(for: .milliseconds(900))
    #expect(try weeksInMoodColor(grid) == Array(repeating: false, count: 5))
  }

  @Test func theSelectedDayAndTheDayUnderTheFingerGetAnOutline() async throws {
    preferences.showsMoodView = true
    let index = 7 + 3 - CalendarGridHelper.leadingEmptySlots(for: 2025)
    let day = items[index].id
    func outlined(_ grid: HostedView) async throws -> Bool {
      defer { grid.close() }
      try await Task.sleep(for: .milliseconds(600))
      let step = CalendarGridHelper.dotSize + 46
      let center = CalendarGridHelper.dotSize / 2
      let edge = 42 + 3 * step + center - CalendarGridHelper.outlineSide(spacing: 46) / 2 + 0.5
      return try grid.image().pixel(atX: Int(edge), y: Int(step + center))[0] < 128
    }
    defer { preferences.showsMoodView = showedMoodView }
    #expect(try await !outlined(grid()))
    #expect(try await outlined(grid(selectedItemId: day)))
    #expect(try await outlined(grid(highlightedItemId: day)))
  }

  @Test func aPartThatAppearsAfterTheSwitchNeverShowsTheOldView() async throws {
    preferences.showsMoodView = true
    var showedMoods: [Bool] = []
    let host = try HostedView(
      MoodViewReader(calendarMoods: calendarMoods, delayFrames: 4) { moodsByDate in
        let _ = showedMoods.append(moodsByDate != nil)
        Color.clear
      }, size: Self.size)
    defer { close(host) }
    try await Task.sleep(for: .milliseconds(200))
    #expect(!showedMoods.isEmpty && !showedMoods.contains(false))
  }

  @Test func aQuickSwitchThereAndBackNeverReachesAPartThatIsStillWaiting() async throws {
    preferences.showsMoodView = false
    var showedMoods: [Bool] = []
    let host = try HostedView(
      MoodViewReader(calendarMoods: calendarMoods, delayFrames: 60) { moodsByDate in
        let _ = showedMoods.append(moodsByDate != nil)
        Color.clear
      }, size: Self.size)
    defer { close(host) }
    preferences.showsMoodView = true
    try await Task.sleep(for: .milliseconds(200))
    preferences.showsMoodView = false
    try await Task.sleep(for: .milliseconds(1300))
    #expect(!showedMoods.isEmpty && !showedMoods.contains(true))
  }

  @Test func theViewIsStillChosenAfterARelaunch() {
    defer { preferences.showsMoodView = showedMoodView }
    for showsMoodView in [true, false] {
      preferences.showsMoodView = showsMoodView
      #expect(UserPreferences().showsMoodView == showsMoodView)
    }
  }

  @Test func movingADoodleAlwaysShowsDoodleView() {
    let moving = CalendarMoods(allMoodsByDate: ["2026-03-14": .good], isMovingDrawing: true)
    let resting = CalendarMoods(allMoodsByDate: ["2026-03-14": .good], isMovingDrawing: false)
    #expect(moving.moodsByDate(showsMoods: true) == nil)
    #expect(resting.moodsByDate(showsMoods: true) == ["2026-03-14": .good])
    #expect(resting.moodsByDate(showsMoods: false) == nil)
  }

  @Test func theSeamTakesTheMoodColorOnlyInMoodView() {
    let day = CalendarDate(year: 2026, month: 3, day: 14)
    let moods = [day.dateString: Mood.low]
    func seam(_ moodsByDate: [String: Mood]?) -> Color.Resolved {
      CalendarMoods.seamColor(for: day.displayDate, moodsByDate: moodsByDate).resolve(in: EnvironmentValues())
    }
    #expect(seam(moods) == Mood.low.color.resolve(in: EnvironmentValues()))
    #expect(seam(nil) == Color.appAccent.resolve(in: EnvironmentValues()))
  }
}
