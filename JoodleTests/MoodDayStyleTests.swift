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
    isInMoveMode: Bool = false, daySide: CGFloat = 55, showsTodayLine: Bool = false, scale: CGFloat = 1, entry: DayEntry? = nil
  ) -> YearGridDotCell {
    let date = dotStyle == .present ? today : yesterday
    return YearGridDotCell(
      dotStyle: dotStyle, hasEntry: false, hasDrawing: entry != nil, entry: entry, entryID: nil,
      isHighlighted: false, isSelected: isSelected, scale: scale, hasAnimated: true, animationDelay: 0,
      isInMoveMode: isInMoveMode, isAvailableForMove: false, isSourceDate: false, month: 3,
      daySide: daySide, showsTodayLine: showsTodayLine,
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

    let today = cell(dotStyle: .present, daySide: side, showsTodayLine: true).doodleSide
    #expect(today / 2 < side / 2 - TodayLine.height)
    #expect(today <= CalendarGridHelper.drawingSize)
  }

  @MainActor @Test func theRaisedPhotoFillsItsSquareAndTheDayFollowsTheMovedDoodle() {
    let day = cell()
    #expect(day.photoSide == 44)
    var raised = day
    raised.isRaised = true
    #expect(raised != day)
    #expect(raised.photoSide * DayRise.magnification == 60)
    var next = raised
    next.pinnedDoodle = Doodle(drawingData: Data([1]))
    #expect(next != raised)
    let narrow = cell(dotStyle: .present, daySide: 40, showsTodayLine: true)
    #expect(narrow.photoSide == narrow.doodleSide)
    var split = day
    split.pitch = CalendarGridHelper.dotSize + CalendarGridHelper.calculateSpacing(
      containerWidth: 320, horizontalPadding: 40, columns: CalendarGridHelper.columns)
    #expect(split != day)
    #expect(split.photoSide + 1 == split.pitch)
  }

  @MainActor @Test func aDayRisesByGrowingAndFadesInFullSizeWithReducedMotion() async throws {
    func outline(at side: CGFloat, reduceMotion: Bool) async throws -> Int {
      let day = Color.clear.modifier(DayRise(rise: 0.5, reduceMotion: reduceMotion, offset: .zero))
      let image = try await snapshot(of: day.frame(width: 200, height: 200), size: CGSize(width: 200, height: 200))
      return try Int(image.pixel(atX: 100 - Int(side / 2), y: 100)[0])
    }
    let halfwaySide = DayRise.side * (1 + DayRise.magnification) / 2 / DayRise.magnification
    #expect(try await outline(at: DayRise.side, reduceMotion: false) > 200)
    #expect(try await (64..<200).contains(outline(at: halfwaySide, reduceMotion: false)))
    #expect(try await (64..<200).contains(outline(at: DayRise.side, reduceMotion: true)))
  }

  /// The screen shows the calendar from 1000 to 1500.
  @MainActor @Test(arguments: [
    (old: 1050, new: 1450, reduceMotion: false, moves: true),
    (old: 900, new: 1050, reduceMotion: false, moves: true),
    (old: 300, new: 1050, reduceMotion: false, moves: false),
    (old: 1050, new: 2300, reduceMotion: false, moves: false),
    (old: nil, new: 1050, reduceMotion: false, moves: false),
    (old: 1050, new: nil, reduceMotion: false, moves: false),
    (old: 1050, new: 1450, reduceMotion: true, moves: false),
  ] as [(old: CGFloat?, new: CGFloat?, reduceMotion: Bool, moves: Bool)])
  func theSquareMovesOnlyBetweenTwoDaysNearTheScreen(old: CGFloat?, new: CGFloat?, reduceMotion: Bool, moves: Bool) {
    #expect(
      RaisedDayLayer<EmptyView>.squareMoves(
        from: old, to: new, viewport: CGRect(x: 0, y: 1000, width: 400, height: 500), pitch: 50,
        reduceMotion: reduceMotion) == moves)
  }

  @MainActor @Test func theSquareMovesInACalendarThatDoesNotScroll() {
    #expect(
      RaisedDayLayer<EmptyView>.squareMoves(from: 50, to: 5000, viewport: nil, pitch: 50, reduceMotion: false))
  }

  @MainActor @Test func todaysDoodleStaysReadableInANarrowGrid() {
    let side = CalendarGridHelper.daySide(spacing: 20)
    #expect(cell(dotStyle: .present, daySide: side, showsTodayLine: true).doodleSide > 24)
  }

  @MainActor @Test func aCalendarCellRedrawsWhenOnlyItsMoodSizeOrTodaysLineChanges() {
    let good = cell(mood: .good, moodView: true)
    #expect(good == cell(mood: .good, moodView: true))
    #expect(good != cell(mood: .low, moodView: true))
    #expect(good != cell(moodView: true))
    #expect(good != cell(mood: .good, moodView: true, daySide: 40))
    #expect(good != cell(mood: .good, moodView: true, showsTodayLine: true))
  }
}
