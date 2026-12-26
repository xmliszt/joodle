//
//  WidgetMoodsTests.swift
//  JoodleTests
//

import Foundation
import Testing

@testable import Joodle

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
