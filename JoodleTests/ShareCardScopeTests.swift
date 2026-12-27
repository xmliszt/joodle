//
//  ShareCardScopeTests.swift
//  JoodleTests
//

import Foundation
import Testing
@testable import Joodle

struct ShareCardScopeTests {
  @Test func dayIsOfferedOnlyWithADay() {
    #expect(ShareCardScope.available(hasDay: true) == [.day, .week, .month, .year])
    #expect(ShareCardScope.available(hasDay: false) == [.week, .month, .year])
  }

  @Test func opensOnDayWithADayElseYear() {
    #expect(ShareCardScope.opening(hasDay: true) == .day)
    #expect(ShareCardScope.opening(hasDay: false) == .year)
  }

  @Test func eachGridScopeOffersItsOwnStyles() {
    #expect(ShareCardScope.day.gridStyles == [])
    #expect(ShareCardScope.week.gridStyles == ShareCardStyle.weekGridStyles)
    #expect(ShareCardScope.month.gridStyles == ShareCardStyle.monthGridStyles)
    #expect(ShareCardScope.year.gridStyles == [
      .yearGridDots, .yearGridJoodles, .yearGridJoodlesOnly, .yearMoodDoodles, .yearMoodFaces,
    ])
  }

  @Test(arguments: [(.week, .weekGrid), (.month, .monthGrid)] as [(ShareCardScope, ShareCardStyle)])
  func aGridScopeOpensOnItsPlainCard(scope: ShareCardScope, style: ShareCardStyle) {
    #expect(scope.gridStyles.first == style)
    #expect(style.moods(from: [:]) == nil)
  }

  @Test func aDayWithADoodleEndsWithBothMoodCards() {
    let styles = ShareCardStyle.dayStyles(for: entry(drawingData: Data([1])), isFuture: false)
    #expect(styles == [.minimal, .excerpt, .detailed] + ShareCardStyle.animatedStyles + [.dayMoodDoodle, .dayMoodFace])
  }

  @Test(arguments: [nil, Data()])
  func aDayWithOnlyANoteHasNoDoodleMoodCard(drawingData: Data?) {
    let styles = ShareCardStyle.dayStyles(for: entry(drawingData: drawingData), isFuture: false)
    #expect(styles == [.minimal, .excerpt, .detailed, .dayMoodFace])
  }

  @Test func aDayWithOnlyAMoodOffersOnlyItsFace() {
    #expect(ShareCardStyle.dayStyles(for: nil, isFuture: false) == [.dayMoodFace])
  }

  @Test func aFutureDayAlsoOffersTheCountdown() {
    let styles = ShareCardStyle.dayStyles(for: entry(drawingData: nil), isFuture: true)
    #expect(styles == [.minimal, .excerpt, .detailed, .anniversary, .dayMoodFace])
  }

  private func entry(drawingData: Data?) -> DayEntry {
    DayEntry(body: "A note", calendarDate: CalendarDate(year: 2026, month: 3, day: 9), drawingData: drawingData)
  }
}

struct ShareSheetMetricsTests {
  @Test func phoneSheetStacksTheControlsUnderTheCard() {
    let metrics = ShareSheetMetrics(size: CGSize(width: 402, height: 800))
    #expect(!metrics.isSideBySide)
    #expect(metrics.previewWidth == 354)  // 402 - 2 × 24
  }

  @Test func shortWideSheetPutsTheControlsBesideTheCard() {
    let metrics = ShareSheetMetrics(size: CGSize(width: 617, height: 570))
    #expect(metrics.isSideBySide)
    #expect(metrics.controlsWidth == 260)
    #expect(metrics.previewWidth == 285)  // 617 - 260 - 3 × 24, beats 570 - 290 stacked
  }

  @Test func largeSheetCapsThePreview() {
    let metrics = ShareSheetMetrics(size: CGSize(width: 1000, height: 1100))
    #expect(metrics.previewWidth == ShareSheetMetrics.maxPreviewWidth)
  }
}
