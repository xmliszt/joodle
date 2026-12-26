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

  @Test func onlyTodayIsMarkedAsToday() {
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
    isInMoveMode: Bool = false, daySide: CGFloat = 55, scale: CGFloat = 1, entry: DayEntry? = nil
  ) -> YearGridDotCell {
    let date = dotStyle == .present ? today : yesterday
    return YearGridDotCell(
      dotStyle: dotStyle, hasEntry: false, hasDrawing: entry != nil, entry: entry, entryID: nil,
      isHighlighted: false, isSelected: isSelected, scale: scale, hasAnimated: true, animationDelay: 0,
      isInMoveMode: isInMoveMode, isAvailableForMove: false, isSourceDate: false, month: 3,
      daySide: daySide,
      moodStyle: moodView ? style(on: date, moodsByDate: mood.map { [date.dateString: $0] } ?? [:]) : nil)
  }

  @MainActor private func image(of cell: YearGridDotCell) async throws -> CGImage {
    try await snapshot(of: cell.frame(width: 100, height: 100), size: CGSize(width: 100, height: 100))
  }

  @MainActor @Test(arguments: [false, true])
  func aSelectedDotKeepsItsColor(moodView: Bool) async throws {
    let plain = try await image(of: cell(mood: .good, moodView: moodView)).pixel(atX: 50, y: 50)
    let selected = try await image(of: cell(mood: .good, moodView: moodView, isSelected: true)).pixel(atX: 50, y: 50)
    #expect(selected == plain)
  }

  @MainActor @Test func aDotUnderAMovedDoodleTakesTheAccent() async throws {
    let target = try await image(of: cell(isSelected: true, isInMoveMode: true)).pixel(atX: 50, y: 50)
    #expect(try await target != image(of: cell(isInMoveMode: true)).pixel(atX: 50, y: 50))
  }

  @MainActor @Test func onlyMoodViewDrawsTodaysLineAndNotWhileTodayIsSelected() async throws {
    func hasLine(_ cell: YearGridDotCell) async throws -> Bool {
      try await image(of: cell).pixel(atX: 50, y: 50 + Int(cell.daySide / 2) - 1)[0] < 128
    }
    #expect(try await hasLine(cell(moodView: true, dotStyle: .present)))
    #expect(try await !hasLine(cell(dotStyle: .present)))
    #expect(try await !hasLine(cell(moodView: true, dotStyle: .present, isSelected: true)))
  }

  /// Return the color of a day's doodle, a band across its middle.
  @MainActor private func doodleColor(isSelected: Bool = false, isInMoveMode: Bool = false) async throws -> [UInt8] {
    let band = stride(from: -30.0, through: 30, by: 3).map {
      PathData(points: [CGPoint(x: 0, y: CANVAS_SIZE / 2 + $0), CGPoint(x: CANVAS_SIZE, y: CANVAS_SIZE / 2 + $0)])
    }
    let entry = DayEntry(body: "", createdAt: Date(), drawingData: try JSONEncoder().encode(band))
    return try await image(of: cell(isSelected: isSelected, isInMoveMode: isInMoveMode, entry: entry)).pixel(atX: 50, y: 50)
  }

  /// Return whether two doodles have the same color. Seams between a doodle's lines shift it by up to 9 levels,
  /// depending on the screen's pixel density.
  private func isSameColor(_ a: [UInt8], _ b: [UInt8]) -> Bool {
    zip(a, b).allSatisfy { abs(Int($0) - Int($1)) <= 16 }
  }

  @MainActor @Test func aSelectedDoodleKeepsItsColor() async throws {
    #expect(try await isSameColor(doodleColor(isSelected: true), doodleColor()))
  }

  @MainActor @Test func aDoodleUnderAMovedDoodleTakesTheAccent() async throws {
    let target = try await doodleColor(isSelected: true, isInMoveMode: true)
    #expect(try await !isSameColor(target, doodleColor(isInMoveMode: true)))
  }

  @MainActor @Test(arguments: [375, 440] as [CGFloat])
  func todaysLineClearsItsDoodleAndTheDayBelow(screenWidth: CGFloat) {
    let spacing = CalendarGridHelper.calculateSpacing(
      containerWidth: screenWidth, horizontalPadding: 40, columns: CalendarGridHelper.columns)
    let side = CalendarGridHelper.daySide(spacing: spacing)
    #expect(side / 2 < CalendarGridHelper.dotSize + spacing - CalendarGridHelper.drawingSize / 2)
    #expect(side <= CalendarGridHelper.drawingSize + CalendarGridHelper.dayPadding)

    let today = cell(moodView: true, dotStyle: .present, daySide: side).doodleSide
    #expect(today / 2 < side / 2 - TodayLine.height)
    #expect(today <= CalendarGridHelper.drawingSize)
  }

  @MainActor @Test func aLensHalfwayThroughItsFadeHasItsFullSizeWithReducedMotion() async throws {
    let lens = Color.white.frame(width: LensGlass.pictureSide, height: LensGlass.pictureSide)
      .modifier(LensGlass(rise: 0.5, bends: true, reduceMotion: true, offset: .zero))
    let image = try await snapshot(of: lens.frame(width: 200, height: 200), size: CGSize(width: 200, height: 200))
    #expect(try image.pixel(atX: 100 - Int(LensGlass.side / 2), y: 100)[0] < 200)
  }

  @MainActor @Test func todaysDoodleStaysReadableInANarrowGrid() {
    let side = CalendarGridHelper.daySide(spacing: 20)
    #expect(cell(moodView: true, dotStyle: .present, daySide: side).doodleSide > 24)
  }

  @MainActor @Test func aCalendarCellRedrawsWhenOnlyTheMoodOrTheDaySizeChanges() {
    let good = cell(mood: .good, moodView: true)
    #expect(good == cell(mood: .good, moodView: true))
    #expect(good != cell(mood: .low, moodView: true))
    #expect(good != cell(moodView: true))
    #expect(good != cell(mood: .good, moodView: true, daySide: 40))
  }
}
