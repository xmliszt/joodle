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

  private func grid(
    entries: [DayEntry] = [], highlightedItemId: String? = nil, selectedItemId: String? = nil,
    isInMoveMode: Bool = false
  ) throws -> HostedView {
    try HostedView(
      ScrollView {
        YearGridView(
          year: 2025, dotsSpacing: 46, horizontalPadding: 42, items: items, entries: entries,
          highlightedItemId: highlightedItemId, selectedItemId: selectedItemId, isInMoveMode: isInMoveMode, moveSourceDateString: nil,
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

  private var middleDay: Int { 7 + 3 - CalendarGridHelper.leadingEmptySlots(for: 2025) }

  /// Return the colors at these distances from the middle day,
  /// and close the grid.
  private func colors(_ grid: HostedView, x: ClosedRange<Int>, y: Int = 0) async throws -> [[UInt8]] {
    defer { close(grid) }
    // Doodles bounce in after a random delay of up to half a second.
    try await Task.sleep(for: .milliseconds(800))
    var image = try grid.image()
    for _ in 0..<20 {
      try await Task.sleep(for: .milliseconds(200))
      let last = image.dataProvider?.data
      image = try grid.image()
      if last == image.dataProvider?.data { break }
    }
    let step = CalendarGridHelper.dotSize + 46
    let center = CalendarGridHelper.dotSize / 2
    return try x.map { try image.pixel(atX: Int(42 + 3 * step + center) + $0, y: Int(step + center) + y) }
  }

  /// Return an entry this many days after the middle day. Its doodle is a filled square.
  private func filledDoodle(daysLater: Int = 0) throws -> DayEntry {
    let ink = stride(from: 0, through: CANVAS_SIZE, by: 3).map {
      PathData(points: [CGPoint(x: 0, y: $0), CGPoint(x: CANVAS_SIZE, y: $0)])
    }
    return DayEntry(
      body: "", createdAt: items[middleDay + daysLater].date, drawingData: try JSONEncoder().encode(ink))
  }

  private func doodleViewGrid(_ doodle: DayEntry, isSelected: Bool = false) throws -> HostedView {
    preferences.showsMoodView = false
    return try grid(entries: [doodle], selectedItemId: isSelected ? items[middleDay].id : nil)
  }

  private var squareEdge: ClosedRange<Int> { -Int(DayRise.side / 2)...(2 - Int(DayRise.side / 2)) }

  @Test(arguments: [false, true])
  func onlyTheSelectedDayRises(moodView: Bool) async throws {
    let day = items[middleDay].id
    func isRaised(_ grid: @autoclosure () throws -> HostedView) async throws -> Bool {
      preferences.showsMoodView = moodView
      return try await colors(grid(), x: squareEdge).contains { $0[0] < 128 }
    }
    #expect(try await isRaised(grid(selectedItemId: day)))
    #expect(try await !isRaised(grid(highlightedItemId: day)), "The day under the finger only grows")
    #expect(try await !isRaised(grid(selectedItemId: day, isInMoveMode: true)))
  }

  @Test func aRaisedDayKeepsItsMoodColor() async throws {
    preferences.showsMoodView = true
    let dot = try await colors(grid(selectedItemId: items[middleDay].id), x: 0...0)[0]
    #expect(Int(dot[0]) > Int(dot[2]) + 60)
  }

  @Test func aRaisedDoodleIsLarger() async throws {
    let doodle = try filledDoodle()
    #expect(try await colors(doodleViewGrid(doodle), x: 26...26)[0][0] > 200)
    #expect(try await colors(doodleViewGrid(doodle, isSelected: true), x: 26...26)[0][0] < 60)
  }

  @Test func aRaisedDayHidesWhatLiesUnderItsSquare() async throws {
    let nextDay = try filledDoodle(daysLater: 1)
    #expect(try await colors(doodleViewGrid(nextDay), x: 33...33)[0][0] < 60)
    #expect(try await colors(doodleViewGrid(nextDay, isSelected: true), x: 33...33)[0][0] > 200)
  }

  @Observable final class Selection {
    var year = 2025
    var day: String?
  }

  private struct ChangingGrid: View {
    let selection: Selection
    var body: some View {
      ScrollView {
        YearGridView(
          year: selection.year, dotsSpacing: 46, horizontalPadding: 42,
          items: AppDataProvider(selectedYear: selection.year).itemsInYear, entries: [], highlightedItemId: nil,
          selectedItemId: selection.day, isInMoveMode: false, moveSourceDateString: nil)
      }
    }
  }

  /// Return whether the square's left edge shows around the day this many days after the middle day.
  private func isSquare(around daysLater: Int, in grid: HostedView) throws -> Bool {
    let step = CalendarGridHelper.dotSize + 46
    let center = CGPoint(
      x: 42 + CGFloat(3 + daysLater) * step + CalendarGridHelper.dotSize / 2,
      y: step + CalendarGridHelper.dotSize / 2)
    let image = try grid.image()
    return try squareEdge.contains { try image.pixel(atX: Int(center.x) + $0, y: Int(center.y))[0] < 128 }
  }

  @Test func theSquareLeavesTheOldDayForTheNewOne() async throws {
    let selection = Selection()
    selection.day = items[middleDay].id
    let grid = try HostedView(ChangingGrid(selection: selection), size: Self.size)
    defer { close(grid) }
    try await Task.sleep(for: .milliseconds(800))
    #expect(try isSquare(around: 0, in: grid))
    selection.day = items[middleDay + 2].id
    try await Task.sleep(for: .milliseconds(1500))
    #expect(try isSquare(around: 2, in: grid))
    #expect(try !isSquare(around: 0, in: grid))
  }

  @Test func anotherYearDropsTheRaisedDayAtOnce() async throws {
    let selection = Selection()
    selection.day = items[middleDay].id
    let grid = try HostedView(ChangingGrid(selection: selection), size: Self.size)
    defer { close(grid) }
    try await Task.sleep(for: .milliseconds(800))
    #expect(try isSquare(around: 0, in: grid))
    selection.year = 2024
    try await Task.sleep(for: .milliseconds(30))
    #expect(try !isSquare(around: 0, in: grid))
  }

  @Test(arguments: [false, true])
  func onlyTodayHasALineAndOnlyWhileItIsNotRaised(moodView: Bool) async throws {
    let year = Calendar.current.component(.year, from: Date())
    let days = AppDataProvider(selectedYear: year).itemsInYear
    let today = try #require(days.first { Calendar.current.isDateInToday($0.date) })
    let otherDay = try #require(days.first { $0.id != today.id })
    /// Return the dark points below the only day of a calendar.
    func line(under day: DateItem, isSelected: Bool = false) async throws -> Int {
      preferences.showsMoodView = moodView
      let host = try HostedView(
        YearGridView(
          year: year, dotsSpacing: 46, horizontalPadding: 42, items: [day], entries: [], highlightedItemId: nil,
          selectedItemId: isSelected ? day.id : nil, isInMoveMode: false, moveSourceDateString: nil,
          calendarMoods: calendarMoods),
        size: Self.size)
      defer { close(host) }
      try await Task.sleep(for: .milliseconds(1000))
      let image = try host.image()
      let step = CalendarGridHelper.dotSize + 46
      let center = CalendarGridHelper.dotSize / 2
      let x = 42 + CGFloat(CalendarGridHelper.leadingEmptySlots(for: year)) * step + center
      // Up to the inside of a raised day's outline.
      return try (24..<Int(DayRise.side / 2) - 2).filter { try image.pixel(atX: Int(x), y: Int(center) + $0)[0] < 128 }.count
    }
    #expect(try await line(under: today) > 0)
    #expect(try await line(under: today, isSelected: true) == 0)
    #expect(try await line(under: otherDay) == 0)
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
