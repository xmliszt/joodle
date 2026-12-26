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

  @MainActor @Test func theSelectedDayGetsAnOutlineAndTodayAnUnderline() throws {
    func marks(on date: CalendarDate, isSelected: Bool) throws -> [Bool] {
      let style = MoodDayStyle(date: date, today: today, isSelected: isSelected, moodsByDate: [:])
      let image = try #require(ImageRenderer(content: MoodDayMarks(style: style, scale: 1)).cgImage)
      let outline = try image.pixel(atX: 0, y: image.height / 2)[3] > 0
      let underline = try image.pixel(atX: image.width / 2, y: image.height - 5)[3] > 0
      return [outline, underline]
    }
    #expect(try marks(on: yesterday, isSelected: false) == [false, false])
    #expect(try marks(on: yesterday, isSelected: true) == [true, false])
    #expect(try marks(on: today, isSelected: false) == [false, true])
  }

  @MainActor @Test func aCalendarCellRedrawsWhenOnlyTheMoodChanges() {
    func cell(_ mood: Mood?) -> YearGridDotCell {
      YearGridDotCell(
        dotStyle: .past, hasEntry: false, hasDrawing: false, entry: nil, entryID: nil,
        isHighlighted: false, isSelected: false, scale: 1, hasAnimated: true, animationDelay: 0,
        isInMoveMode: false, isAvailableForMove: false, isSourceDate: false, month: 3,
        moodStyle: style(on: yesterday, moodsByDate: mood.map { [yesterday.dateString: $0] } ?? [:]))
    }
    #expect(cell(.good) == cell(.good))
    #expect(cell(.good) != cell(.low))
    #expect(cell(.good) != cell(nil))
  }
}
