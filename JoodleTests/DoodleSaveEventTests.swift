import Foundation
import Testing

@testable import Joodle

struct DoodleSaveEventTests {
  private func slot(_ data: Data?, day: CalendarDate = .today()) -> DayEntry.DrawingSlot {
    let entry = data.map { DayEntry(body: "", calendarDate: day, drawingData: $0) }
    return .init(date: day, entry: entry, index: 0)
  }

  @Test(arguments: [PhotoLink.Role.kept, .traced, nil])
  func newDrawingTodayCountsOnlyAKeptPhoto(role: PhotoLink.Role?) throws {
    var stroke = PathData(points: [.zero], isDot: true)
    stroke.photo = role.map { PhotoLink(role: $0) }
    let drawing = slot(try JSONEncoder().encode([stroke]))
    var visit = DoodleSaveEvent.Visit()
    let saved = visit.record(drawing, replacing: slot(nil), tutorial: false)
    let event = try #require(saved)
    #expect(event.properties == [.isNew: true, .isToday: true, .hasPhoto: role == .kept])
  }

  @Test func aBackgroundSaveAndDismissalCountOnceUntilTheCanvasReopens() throws {
    let day = CalendarDate(year: 2025, month: 1, day: 1)
    let original = slot(Data([1]), day: day)
    let background = slot(Data([2]), day: day)
    let dismissed = slot(Data([3]), day: day)
    var visit = DoodleSaveEvent.Visit()
    let saved = visit.record(background, replacing: original, tutorial: false)
    let event = try #require(saved)
    #expect(event.properties == [.isNew: false, .isToday: false, .hasPhoto: false])
    #expect(visit.record(dismissed, replacing: background, tutorial: false) == nil)
    visit = .init()
    #expect(visit.record(original, replacing: dismissed, tutorial: false) != nil)
  }

  @Test func aRejectedWriteLeavesTheRetryEligible() {
    var visit = DoodleSaveEvent.Visit()
    #expect(visit.record(nil, replacing: slot(nil), tutorial: false) == nil)
    #expect(visit.record(slot(Data([1])), replacing: slot(nil), tutorial: false) != nil)
  }

  @Test(arguments: [nil, Data([1])])
  func clearingOrLeavingTheDrawingUnchangedDoesNotCount(result: Data?) {
    var visit = DoodleSaveEvent.Visit()
    #expect(visit.record(slot(result), replacing: slot(Data([1])), tutorial: false) == nil)
  }

  @Test func theTutorialDoesNotCount() {
    var visit = DoodleSaveEvent.Visit()
    #expect(visit.record(slot(Data([1])), replacing: slot(nil), tutorial: true) == nil)
  }
}
