import Foundation
import SwiftData
import Testing
@testable import Joodle

@MainActor
struct DayMergeTests {
  private let fixture = DoodlePhotoTests()

  @Test func aFullDayStaysVisibleWhenANoteArrivesDuringDrawing() throws {
    let context = ModelContext(try fixture.store())
    let day = fixture.day
    let full = DayEntry(body: "", calendarDate: day, drawingData: Data([2]))
    full.appendDoodle(drawingData: Data([3]), thumbnail20: nil, thumbnail200: nil)
    context.insert(full)
    try context.save()
    let slot = DayEntry.DrawingSlot(date: day, entry: full, index: 2)
    let incoming = DayEntry(body: "Note", calendarDate: day, drawingData: Data([1]))
    context.insert(incoming)
    try context.save()
    _ = try slot.save(Data([4]), in: context)
    let rows = [incoming, full]
    #expect(!DayEntry.mergeSelectedDuplicates(rows, in: context))
    #expect(DayEntry.preferredEntry(for: day.displayDate, in: rows) === full)
    #expect(DayEntry.entriesByDate(rows)[day.dateString] === full)
    #expect(full.doodleCount == 3)
    #expect(try DayEntry.records(on: day, in: context).count == 2)
  }

  @Test func onlySyncedContentCanBreakATie() throws {
    let context = ModelContext(try fixture.store())
    let a = DayEntry(body: "A", calendarDate: fixture.day, drawingData: Data([1]))
    let b = DayEntry(body: "A", calendarDate: fixture.day, drawingData: Data([1]))
    context.insert(a)
    context.insert(b)
    let extra = Doodle(drawingData: Data([2]))
    a.setDoodles(a.doodles + [extra])
    b.setDoodles(b.doodles + [Doodle(id: extra.id, drawingData: Data([2]), thumbnail20: Data([1]))])
    try context.save()
    #expect(!DayEntry.mergeSelectedDuplicates([b, a], in: context))
    #expect(try DayEntry.records(on: fixture.day, in: context).count == 2)
    b.body = "B"
    #expect(DayEntry.prefers(a, b))
    b.body = ""
    #expect(DayEntry.prefers(a, b))
    b.body = "A"
    b.updateDoodle(at: 1, drawingData: Data([3]), thumbnail20: nil, thumbnail200: nil)
    #expect(DayEntry.prefers(a, b))
    let other = Doodle(drawingData: extra.drawingData)
    b.setDoodles([b.doodles[0], other])
    #expect(DayEntry.prefers(a, b) != DayEntry.prefers(b, a))
  }
}
