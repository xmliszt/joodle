//
//  MoodDayStyleTests.swift
//  JoodleTests
//

import SwiftUI
import Testing

@testable import Joodle

struct MoodDayStyleTests {
  private let today = CalendarDate(year: 2026, month: 3, day: 14)
  private let yesterday = CalendarDate(year: 2026, month: 3, day: 13)
  private let tomorrow = CalendarDate(year: 2026, month: 3, day: 15)

  private func style(
    on date: CalendarDate, moodsByDate: [String: Mood] = [:]
  ) -> MoodDayStyle {
    MoodDayStyle(date: date, today: today, moodsByDate: moodsByDate)
  }

  private func resolved(_ color: Color) -> Color.Resolved { color.resolve(in: EnvironmentValues()) }

  @Test func aDayTakesItsOwnMoodColor() {
    let moods: [String: Mood] = [yesterday.dateString: .low, today.dateString: .great]
    #expect(resolved(style(on: yesterday, moodsByDate: moods).color) == resolved(Mood.low.color))
    #expect(resolved(style(on: today, moodsByDate: moods).color) == resolved(Mood.great.color))
  }

  @Test func aDayWithoutAMoodIsGrayAndAFutureDayIsFaint() {
    #expect(resolved(style(on: yesterday).color) == resolved(Mood.color(of: nil)))
    #expect(resolved(style(on: tomorrow).color).opacity < 0.2)
  }

  @Test func aFutureDayIgnoresAStoredMood() {
    #expect(style(on: tomorrow, moodsByDate: [tomorrow.dateString: .good]) == style(on: tomorrow))
  }

  @Test func onlyTodayIsUnderlined() {
    #expect([yesterday, today, tomorrow].map { style(on: $0).isToday } == [false, true, false])
  }

  @Test func voiceOverReadsTheMoodExceptOnAFutureDay() {
    let moods: [String: Mood] = [today.dateString: .great]
    #expect(style(on: today, moodsByDate: moods).accessibilityValue?.key == "Great")
    #expect(style(on: yesterday).accessibilityValue?.key == "No mood")
    #expect(style(on: tomorrow).accessibilityValue == nil)
  }

  @MainActor @Test func aTintedDotAndItsNoteRingKeepTheirColorWhileHighlighted() async throws {
    let dot = DotView(
      size: 40, highlighted: true, withEntry: true, dotStyle: .present, scale: 1,
      tint: Color(.sRGB, red: 0, green: 0, blue: 1))
    let image = try await snapshot(of: dot.frame(width: 200, height: 200), size: CGSize(width: 200, height: 200))
    #expect(try image.pixel(atX: 100, y: 100) == [0, 0, 255, 255])
    #expect(try image.pixel(atX: 160, y: 100) == [0, 0, 255, 255])
  }

  @MainActor @Test func aTintedDotGetsNoGlassWhileHighlighted() async throws {
    func pixels(highlighted: Bool) async throws -> CFData? {
      let dot = DotView(
        size: 40, highlighted: highlighted, withEntry: false, dotStyle: .present, scale: 1, tint: .blue)
      let size = CGSize(width: 200, height: 200)
      return try await snapshot(of: dot.frame(width: 200, height: 200), size: size).dataProvider?.data
    }
    #expect(try await pixels(highlighted: true) == pixels(highlighted: false))
  }

  private func cell(
    mood: Mood? = nil, moodView: Bool = false, dotStyle: DotStyle = .past, isSelected: Bool = false,
    isInMoveMode: Bool = false, outlineSide: CGFloat = 55, scale: CGFloat = 1, entry: DayEntry? = nil
  ) -> YearGridDotCell {
    let date = dotStyle == .present ? today : yesterday
    return YearGridDotCell(
      dotStyle: dotStyle, hasEntry: false, hasDrawing: entry != nil, entry: entry, entryID: nil,
      isHighlighted: false, isSelected: isSelected, scale: scale, hasAnimated: true, animationDelay: 0,
      isInMoveMode: isInMoveMode, isAvailableForMove: false, isSourceDate: false, month: 3,
      outlineSide: outlineSide,
      moodStyle: moodView ? style(on: date, moodsByDate: mood.map { [date.dateString: $0] } ?? [:]) : nil)
  }

  /// Return whether the day's outline and underline are drawn, and its dot's color.
  @MainActor private func marks(
    of cell: YearGridDotCell
  ) async throws -> (outline: Bool, underline: Bool, dot: [UInt8]) {
    let image = try await snapshot(of: cell.frame(width: 100, height: 100), size: CGSize(width: 100, height: 100))
    func isDrawn(_ x: Int, _ y: Int) throws -> Bool { try image.pixel(atX: x, y: y)[0] < 128 }
    let bottom = 50 + Int(cell.outlineSide / 2) - 1
    return (try isDrawn(50, 50 - Int(cell.outlineSide / 2)), try isDrawn(50, bottom), try image.pixel(atX: 50, y: 50))
  }

  @MainActor @Test(arguments: [false, true])
  func theSelectedDayGetsAnOutlineAndKeepsItsColor(moodView: Bool) async throws {
    let plain = try await marks(of: cell(mood: .good, moodView: moodView))
    let selected = try await marks(of: cell(mood: .good, moodView: moodView, isSelected: true))
    #expect(!plain.outline)
    #expect(selected.outline)
    #expect(selected.dot == plain.dot)
  }

  @MainActor @Test func aDayUnderAMovedDoodleGetsTheAccentAndNoOutline() async throws {
    let moving = try await marks(of: cell(isSelected: true, isInMoveMode: true))
    #expect(!moving.outline)
    #expect(try await moving.dot != marks(of: cell()).dot)
  }

  @MainActor @Test func onlyMoodViewUnderlinesToday() async throws {
    #expect(try await marks(of: cell(moodView: true, dotStyle: .present)).underline)
    #expect(try await !marks(of: cell(dotStyle: .present)).underline)
  }

  /// Return the color of a day's doodle, a band across its whole width, and where the ink to its left begins.
  @MainActor private func doodleBand(
    isSelected: Bool = false, isInMoveMode: Bool = false
  ) async throws -> (color: [UInt8], left: Int) {
    let band = stride(from: -30.0, through: 30, by: 3).map {
      PathData(points: [CGPoint(x: 0, y: CANVAS_SIZE / 2 + $0), CGPoint(x: CANVAS_SIZE, y: CANVAS_SIZE / 2 + $0)])
    }
    let entry = DayEntry(body: "", createdAt: Date(), drawingData: try JSONEncoder().encode(band))
    let cell = cell(isSelected: isSelected, isInMoveMode: isInMoveMode, entry: entry)
    let image = try await snapshot(of: cell.frame(width: 100, height: 100), size: CGSize(width: 100, height: 100))
    let outline = isSelected && !isInMoveMode ? Int(cell.outlineSide / 2) - 3 : 50
    let left = try #require(try (50 - outline..<50).first { try image.pixel(atX: $0, y: 50).prefix(3).contains { channel in channel < 200 } })
    return (try image.pixel(atX: 50, y: 50), left)
  }

  @MainActor @Test func aSelectedDoodleKeepsItsColorAndShrinksInsideTheOutline() async throws {
    let plain = try await doodleBand()
    let selected = try await doodleBand(isSelected: true)
    #expect(selected.color == plain.color)
    #expect(selected.left > plain.left)
  }

  @MainActor @Test func aDoodleUnderAMovedDoodleTakesTheAccent() async throws {
    #expect(try await doodleBand(isSelected: true, isInMoveMode: true).color != doodleBand().color)
  }

  @MainActor @Test func theOutlineGrowsWithTheDoodleUnderTheFinger() async throws {
    let entry = DayEntry(body: "", createdAt: Date(), drawingData: Data())
    let cell = cell(isSelected: true, outlineSide: 40, scale: 2, entry: entry)
    let image = try await snapshot(of: cell.frame(width: 100, height: 100), size: CGSize(width: 100, height: 100))
    #expect(try image.pixel(atX: 10, y: 50)[0] < 128)
  }

  @MainActor @Test(arguments: [375, 440] as [CGFloat])
  func theOutlineClearsItsDoodleAndTheDaysAround(screenWidth: CGFloat) {
    let spacing = CalendarGridHelper.calculateSpacing(
      containerWidth: screenWidth, horizontalPadding: 40, columns: CalendarGridHelper.columns)
    let side = CalendarGridHelper.outlineSide(spacing: spacing)
    let reachOfNextDoodle = CalendarGridHelper.dotSize + spacing - CalendarGridHelper.drawingSize / 2
    #expect(side / 2 < reachOfNextDoodle)
    #expect(side <= CalendarGridHelper.drawingSize + CalendarGridHelper.outlinePadding)

    let doodle = cell(isSelected: true, outlineSide: side).doodleSide
    let curveCenter = side / 2 - DayMarks.cornerRadius
    let corner = max(doodle / 2 - curveCenter, 0) * 2.squareRoot()
    #expect(corner < DayMarks.cornerRadius - DayMarks.lineWidth, "The doodle's corner stays inside the round corner")
    #expect(doodle / 2 < side / 2 - DayMarks.lineWidth)

    let today = cell(moodView: true, dotStyle: .present, outlineSide: side).doodleSide
    #expect(today / 2 < side / 2 - DayMarks.lineWidth, "Today's doodle stays above the underline")
    #expect(today <= CalendarGridHelper.drawingSize)
  }

  @MainActor @Test func aSelectedDoodleStaysReadableInANarrowGrid() {
    #expect(cell(isSelected: true, outlineSide: CalendarGridHelper.outlineSide(spacing: 20)).doodleSide > 24)
  }

  @MainActor @Test func aCalendarCellRedrawsWhenOnlyTheMoodOrTheOutlineSizeChanges() {
    let good = cell(mood: .good, moodView: true)
    #expect(good == cell(mood: .good, moodView: true))
    #expect(good != cell(mood: .low, moodView: true))
    #expect(good != cell(moodView: true))
    #expect(good != cell(mood: .good, moodView: true, outlineSide: 40))
  }
}
