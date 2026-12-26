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
    isInMoveMode: Bool = false, contrast: UIAccessibilityContrast = .normal, reduceTransparency: Bool = false
  ) throws -> HostedView {
    try HostedView(
      ScrollView {
        YearGridView(
          year: 2025, dotsSpacing: 46, horizontalPadding: 42, items: items, entries: entries,
          highlightedItemId: highlightedItemId, selectedItemId: selectedItemId, isInMoveMode: isInMoveMode, moveSourceDateString: nil,
          calendarMoods: calendarMoods)
      }
      .environment(\._accessibilityReduceTransparency, reduceTransparency), size: Self.size, contrast: contrast)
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

  /// Return the colors at these distances from a day of the second week, the middle one unless
  /// a column is given, and close the grid.
  private func colors(_ grid: HostedView, column: Int = 3, x: ClosedRange<Int>, y: Int = 0) async throws -> [[UInt8]] {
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
    return try x.map { try image.pixel(atX: Int(42 + CGFloat(column) * step + center) + $0, y: Int(step + center) + y) }
  }

  /// Return an entry this many days after the middle day. Its doodle is a filled square,
  /// without this share of it on the left.
  private func filledDoodle(daysLater: Int = 0, emptyShare: CGFloat = 0) throws -> DayEntry {
    let ink = stride(from: 0, through: CANVAS_SIZE, by: 3).map {
      PathData(points: [CGPoint(x: CANVAS_SIZE * emptyShare, y: $0), CGPoint(x: CANVAS_SIZE, y: $0)])
    }
    return DayEntry(
      body: "", createdAt: items[middleDay + daysLater].date, drawingData: try JSONEncoder().encode(ink))
  }

  private func doodleViewGrid(_ doodle: DayEntry, isSelected: Bool = false) throws -> HostedView {
    preferences.showsMoodView = false
    return try grid(entries: [doodle], selectedItemId: isSelected ? items[middleDay].id : nil)
  }

  @Test(arguments: [false, true])
  func onlyTheSelectedDayGetsALens(moodView: Bool) async throws {
    preferences.showsMoodView = moodView
    let day = items[middleDay].id
    let edge = -Int(LensGlass.side / 2)...(2 - Int(LensGlass.side / 2))
    func hasLens(_ grid: HostedView) async throws -> Bool {
      try await colors(grid, x: edge).contains { $0[0] < 128 }
    }
    #expect(try await hasLens(grid(selectedItemId: day)))
    #expect(try await !hasLens(grid(highlightedItemId: day)), "The day under the finger only grows")
    #expect(try await !hasLens(grid(selectedItemId: day, isInMoveMode: true)))
  }

  @Test func theLensShowsTheMoodColorInMoodView() async throws {
    preferences.showsMoodView = true
    let dot = try await colors(grid(selectedItemId: items[middleDay].id), x: 0...0)[0]
    #expect(Int(dot[0]) > Int(dot[2]) + 60)
  }

  @Test func theLensShowsTheSelectedDoodleLarger() async throws {
    let doodle = try filledDoodle()
    #expect(try await colors(doodleViewGrid(doodle), x: 26...26)[0][0] > 200)
    #expect(try await colors(doodleViewGrid(doodle, isSelected: true), x: 26...26)[0][0] < 60)
  }

  @Test(arguments: [(day: 1, x: 29, y: 0), (day: 7, x: 0, y: 29)])
  func theLensCoversTheNextDayAndTheNextWeek(neighbor: (day: Int, x: Int, y: Int)) async throws {
    let doodle = try filledDoodle(daysLater: neighbor.day)
    let x = neighbor.x...neighbor.x
    #expect(try await colors(doodleViewGrid(doodle), x: x, y: neighbor.y)[0][0] < 60)
    #expect(try await colors(doodleViewGrid(doodle, isSelected: true), x: x, y: neighbor.y)[0][0] > 200)
  }

  @Test func theEdgeOfTheLensBendsTheNextDayInward() async throws {
    let edge = try await colors(doodleViewGrid(filledDoodle(daysLater: 1), isSelected: true), x: 32...32)
    #expect(edge[0][0] < 100, "Without the bend the next day starts at 33.6")
  }

  @Test(arguments: [(contrast: .high, reduceTransparency: false), (contrast: .normal, reduceTransparency: true)]
    as [(contrast: UIAccessibilityContrast, reduceTransparency: Bool)])
  func theLensShowsOnlyItsOwnDayWithIncreasedContrastOrReducedTransparency(
    setting: (contrast: UIAccessibilityContrast, reduceTransparency: Bool)
  ) async throws {
    preferences.showsMoodView = false
    let grid = try grid(
      entries: [filledDoodle(daysLater: 1)], selectedItemId: items[middleDay].id,
      contrast: setting.contrast, reduceTransparency: setting.reduceTransparency)
    #expect(try await colors(grid, x: 34...36).allSatisfy { $0[0] > 200 })
  }

  @Test func theLensOfTheFirstDayOfAWeekDoesNotShowTheWeekBeforeBesideIt() async throws {
    preferences.showsMoodView = false
    let grid = try grid(entries: [filledDoodle(daysLater: -4)], selectedItemId: items[middleDay - 3].id)
    #expect(try await colors(grid, column: 0, x: -36...(-34)).allSatisfy { $0[0] > 200 })
  }

  @Test func theRimOfTheLensSplitsRedFromBlue() async throws {
    let doodle = try filledDoodle(daysLater: 1, emptyShare: 0.33)
    let rim = try await colors(doodleViewGrid(doodle, isSelected: true), x: 34...38)
    #expect(rim.contains { abs(Int($0[0]) - Int($0[2])) > 30 })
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
