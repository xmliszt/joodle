import Foundation
import SwiftData
import Testing
@testable import Joodle

extension DoodlePhotoTests {
  @Test func movingTheSecondDoodlePinsOnlyItsOwnPhotoUntilItMoves() throws {
    let store = try store()
    let context = ModelContext(store)
    let first = try drawing(kept)
    let second = try drawing(PhotoLink(role: .kept, ink: .white))
    let entry = DayEntry(body: "note", calendarDate: day, drawingData: first)
    let next = CalendarDate(year: 2026, month: 12, day: 23)
    let target = DayEntry(body: "", calendarDate: next, drawingData: first)
    context.insert(entry)
    context.insert(target)
    #expect(entry.appendDoodle(drawingData: second, thumbnail20: nil, thumbnail200: nil))
    try context.save()

    let moving = Slot(date: day, entry: entry, index: 1)
    let empty = Slot(date: day, entry: entry, index: 2)
    #expect(empty.doodle(in: entry) == nil)
    #expect(moving.doodle(in: nil) == nil)
    let chosen = try #require(moving.doodle(in: entry))
    #expect(chosen.drawingData == second)
    #expect(target.appendDoodle(drawingData: chosen.drawingData, thumbnail20: nil, thumbnail200: nil))
    entry.removeDoodle(at: moving.index)
    #expect(moving.doodle(in: entry) == nil)
    #expect(moving.doodle(in: target) == nil)
    #expect(entry.drawingData == first && entry.body == "note")
    let previous = Slot(date: next, entry: target, index: 0)
    target.removeDoodle(at: 0)
    let promoted = Slot(date: next, entry: target, index: 0)
    #expect(previous.doodleID == promoted.doodleID)
    #expect(previous.doodle(in: target) == nil)
    #expect(promoted.doodle(in: target)?.drawingData == second)
  }
}
