//
//  WidgetMoodsTests.swift
//  JoodleTests
//

import Foundation
import Testing
import WidgetKit

@testable import Joodle

struct WidgetDataTests {
  private let day = CalendarDate(year: 2026, month: 3, day: 14)

  /// Run `check` with settings and a drawings folder of its own.
  private func withStore(_ check: (UserDefaults, URL) throws -> Void) throws {
    let suite = "WidgetDataTests-\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    let directory = FileManager.default.temporaryDirectory.appending(path: suite)
    defer {
      defaults.removePersistentDomain(forName: suite)
      try? FileManager.default.removeItem(at: directory)
    }
    try check(defaults, directory)
  }

  private func pictures(for drawings: URL) throws -> WidgetPictureWriter {
    try WidgetPictureWriter(container: DoodlePhotoTests().store(), directory: drawings.appending(path: "pictures"))
  }

  @Test func theMoodsAreSavedWhenADrawingFileCannotBeWritten() throws {
    try withStore { defaults, directory in
      // A file where the folder should be makes every write in it fail.
      try Data().write(to: directory)
      _ = WidgetHelper.saveWidgetData(
        entries: [], moodsByDate: [day.dateString: .good], to: defaults, drawingsIn: directory,
        pictures: try pictures(for: directory), while: { true })
      #expect(WidgetMoodStore.load(from: defaults) == [day.dateString: .good])
    }
  }

  @Test func onlyAChangeIsReported() throws {
    try withStore { defaults, directory in
      let pictures = try pictures(for: directory)
      func changes(ink: String, note: String = "", mood: Mood) -> Bool {
        let entry = DayEntry(body: note, calendarDate: day, drawingData: Data(ink.utf8))
        return WidgetHelper.saveWidgetData(
          entries: [.init(entry)], moodsByDate: [day.dateString: mood], to: defaults, drawingsIn: directory,
          pictures: pictures, while: { true })
      }
      #expect(changes(ink: "a", mood: .good))
      #expect(!changes(ink: "a", mood: .good))
      #expect(changes(ink: "a", mood: .low))
      #expect(changes(ink: "b", mood: .low))
      #expect(changes(ink: "b", note: "Sunny", mood: .low))
    }
  }
}

struct WidgetMoodsTests {
  private let past = "2026-03-13"
  private let today = "2026-03-14"
  private let future = "2026-03-15"

  private func mark(
    _ display: WidgetMoodDisplay, on date: String, mood: Mood? = nil, hasDrawing: Bool, fullColor: Bool = true
  ) -> WidgetMoods.Mark? {
    WidgetMoods(display: display, moodsByDate: mood.map { [date: $0] } ?? [:], today: today)
      .mark(on: date, hasDrawing: hasDrawing, fullColor: fullColor)
  }

  @Test(arguments: [true, false])
  func plainDoodlesNeverShowAMood(fullColor: Bool) {
    #expect(mark(.doodles, on: past, mood: .good, hasDrawing: true, fullColor: fullColor) == nil)
  }

  @Test(arguments: [
    (.coloredDoodles, .good, true, .doodle(.good)), (.coloredDoodles, nil, true, .doodle(nil)),
    (.coloredDoodles, .low, false, .dot(.low)), (.coloredDoodles, nil, false, .dot(nil)),
    (.faces, .awful, true, .face(.awful)), (.faces, nil, true, .dot(nil)),
  ] as [(WidgetMoodDisplay, Mood?, Bool, WidgetMoods.Mark)])
  func aDayUpToTodayShowsItsMoodOrGray(
    display: WidgetMoodDisplay, mood: Mood?, hasDrawing: Bool, expected: WidgetMoods.Mark
  ) {
    #expect(mark(display, on: past, mood: mood, hasDrawing: hasDrawing) == expected)
    #expect(mark(display, on: today, mood: mood, hasDrawing: hasDrawing) == expected)
  }

  @Test(arguments: [
    (.dot(nil), true), (.futureDot, true), (.dot(.good), false), (.doodle(nil), false),
  ] as [(WidgetMoods.Mark, Bool)])
  func onlyADotWithoutAMoodIsEmpty(mark: WidgetMoods.Mark, isEmpty: Bool) {
    #expect(mark.isEmptyDot == isEmpty)
  }

  @Test func coloredDoodlesBecomeFacesWithoutFullColor() {
    #expect(mark(.coloredDoodles, on: past, mood: .great, hasDrawing: true, fullColor: false) == .face(.great))
  }

  @Test(arguments: [(.fullColor, true), (.accented, true), (.vibrant, false)] as [(WidgetRenderingMode, Bool)])
  func moodColorsStayExceptWhereWidgetsHaveOnlyBrightness(mode: WidgetRenderingMode, keepsMoodColors: Bool) {
    #expect(mode.keepsMoodColors == keepsMoodColors)
  }

  @Test func aDoodleWithoutAMoodStaysWithoutFullColor() {
    #expect(mark(.coloredDoodles, on: past, hasDrawing: true, fullColor: false) == .doodle(nil))
  }

  @Test(arguments: [WidgetMoodDisplay.coloredDoodles, .faces])
  func aFutureDayNeverShowsAMood(display: WidgetMoodDisplay) {
    #expect(mark(display, on: future, mood: .good, hasDrawing: false) == .futureDot)
  }

  @Test func aFutureDoodleStaysWithoutItsMood() {
    #expect(mark(.coloredDoodles, on: future, mood: .good, hasDrawing: true) == .doodle(nil))
  }

  @Test(arguments: [
    (.coloredDoodles, ["2026-03-12"], true), (.coloredDoodles, ["2026-03-15"], true),
    (.coloredDoodles, ["2026-03-12", "2026-03-13"], false), (.faces, [], false), (.doodles, [], false),
  ] as [(WidgetMoodDisplay, [String], Bool)])
  func onlyAPreviewWithoutAColoredDoodleNeedsSamples(display: WidgetMoodDisplay, doodleDays: [String], expected: Bool) {
    let moods = WidgetMoods(display: display, moodsByDate: [past: .good, future: .good], today: today)
    #expect(moods.needsSampleDoodles(on: doodleDays) == expected)
  }

  @Test(arguments: [("2027-01-01", 365), ("2026-12-31", 365), ("2028-02-29", 366)])
  func aSampleFillsTheYearAndTheWeekAroundADayWithAFewEmptyDays(day: String, daysInYear: Int) throws {
    let date = try #require(CalendarDate(dateString: day)).displayDate
    let sample = WidgetMoods.sample(.faces, around: date) { CalendarDate.from($0).dateString }
    func shownDays(from start: Date, count: Int) -> Int {
      (0..<count).filter { offset in
        let date = Calendar.current.date(byAdding: .day, value: offset, to: start) ?? start
        return sample.mood(on: CalendarDate.from(date).dateString) != nil
      }.count
    }
    let year = try #require(Calendar.current.dateInterval(of: .year, for: date))
    let shown = shownDays(from: year.start, count: daysInYear)
    #expect(shown > daysInYear * 3 / 4 && shown < daysInYear)
    for offset in -6...0 {
      let weekStart = try #require(Calendar.current.date(byAdding: .day, value: offset, to: date))
      #expect((5...6).contains(shownDays(from: weekStart, count: 7)))
    }
  }

  @Test func savedMoodsLoadAndUnknownOnesAreSkipped() throws {
    let suite = "WidgetMoodsTests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    #expect(WidgetMoodStore.load(from: defaults).isEmpty)
    WidgetMoodStore.save([past: .good, today: .awful], to: defaults)
    #expect(WidgetMoodStore.load(from: defaults) == [past: .good, today: .awful])
    defaults.set([past: "good", today: "ecstatic"], forKey: WidgetMoodStore.key)
    #expect(WidgetMoodStore.load(from: defaults) == [past: .good])
  }
}
