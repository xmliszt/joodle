import Foundation
import SwiftData
import Testing
@testable import Joodle

@MainActor extension DoodlePhotoTests {
  private var next: CalendarDate { "2026-12-23" }

  @Test func onlyAPhotoCarouselFollowsTheOpenPage() throws {
    let lines = try JSONEncoder().encode([line])
    let picture = try drawing(kept)
    let entry = DayEntry(body: "", calendarDate: day, drawingData: picture)
    #expect(entry.raisedDoodle(at: 0) == nil)
    entry.drawingData = try drawing(PhotoLink(role: .traced))
    #expect(entry.appendDoodle(drawingData: lines, thumbnail20: nil, thumbnail200: nil))
    #expect(entry.raisedDoodle(at: 1) == nil)
    entry.drawingData = picture
    #expect(entry.raisedDoodle(at: 1)?.drawingData == lines)
    #expect(entry.raisedDoodle(at: 2)?.drawingData == picture)
  }

  @Test func movingTheSecondDoodlePinsOnlyItsOwnPhotoUntilItMoves() throws {
    let store = try store()
    let context = ModelContext(store)
    let first = try drawing(kept)
    let second = try drawing(PhotoLink(role: .kept, ink: .white))
    let entry = DayEntry(body: "", calendarDate: day, drawingData: first)
    let target = DayEntry(body: "", calendarDate: next, drawingData: first)
    context.insert(entry)
    context.insert(target)
    #expect(entry.appendDoodle(drawingData: second, thumbnail20: Data([1]), thumbnail200: Data([2])))
    try context.save()

    entry.body = "note"
    let moving = Slot(date: day, entry: entry, index: 1)
    let empty = Slot(date: day, entry: entry, index: 2)
    #expect(empty.doodle(in: entry) == nil)
    #expect(moving.doodle(in: nil) == nil)
    #expect(moving.doodle(in: entry)?.drawingData == second)
    try moving.move(to: next, in: context)
    #expect(entry.doodles.map(\.drawingData) == [first])
    #expect(target.doodles.map(\.drawingData) == [first, second])

    let reader = ModelContext(store)
    let source = try #require(try DayEntry.records(on: day, in: reader).first)
    let moved = try #require(try DayEntry.records(on: next, in: reader).first)
    #expect(moving.doodle(in: source) == nil)
    #expect(moving.doodle(in: moved) == nil)
    #expect(source.drawingData == first && source.body == "note")
    #expect(moved.doodles.map(\.drawingData) == [first, second])
    #expect(moved.doodles.last?.thumbnail20 == Data([1]))
    #expect(moved.doodles.last?.thumbnail200 == Data([2]))
    let previous = Slot(date: next, entry: moved, index: 0)
    moved.removeDoodle(at: 0)
    let promoted = Slot(date: next, entry: moved, index: 0)
    #expect(previous.doodleID == promoted.doodleID)
    #expect(previous.doodle(in: moved) == nil)
    #expect(promoted.doodle(in: moved)?.drawingData == second)
  }

  @Test func movingTheOnlyDoodleRemovesTheEmptyDayAndKeepsItsPhoto() throws {
    let store = try store()
    let slot = try first(store)
    let context = ModelContext(store)
    #expect(throws: Slot.PhotoError.self) { try slot.move(to: day, in: context) }
    let unrelated: CalendarDate = "2026-12-24"
    context.insert(DayEntry(body: "note", calendarDate: unrelated))
    #expect(throws: CocoaError.self) {
      try slot.move(to: next, in: context) { _ in throw CocoaError(.fileWriteUnknown) }
    }
    #expect(!context.hasChanges)
    #expect(try DayEntry.records(on: unrelated, in: ModelContext(store)).first?.body == "note")
    #expect(try DayEntry.records(on: next, in: ModelContext(store)).isEmpty)
    try slot.move(to: next, in: context)
    let reader = ModelContext(store)
    #expect(try DayEntry.records(on: day, in: reader).isEmpty)
    #expect(try DayEntry.records(on: next, in: reader).first?.drawingData == slot.data)
    #expect(try photos(store).map(\.photoID) == [slot.photo?.photoID.uuidString])
    #expect(throws: Slot.PhotoError.self) { try slot.move(to: next, in: context) }
  }

  @Test(arguments: [2, 3, 4])
  func movingChecksEveryDestinationRowBeforeCommitting(occupied: Int) throws {
    let store = try store()
    let slot = try first(store)
    let context = ModelContext(store)
    let first = DayEntry(body: "note", calendarDate: next, drawingData: Data([1]))
    let second = DayEntry(body: "", calendarDate: next, drawingData: Data([2]))
    for index in 2..<occupied {
      let target = index == 2 ? first : second
      #expect(target.appendDoodle(drawingData: Data([UInt8(index + 1)]), thumbnail20: nil, thumbnail200: nil))
    }
    context.insert(first)
    context.insert(second)
    try context.save()
    #expect(DayEntry.canMerge([first, second], reserving: 1) == (occupied == 2))
    if occupied == 2 {
      #expect(throws: CocoaError.self) {
        try slot.move(to: next, in: context) { _ in throw CocoaError(.fileWriteUnknown) }
      }
      #expect(try DayEntry.records(on: next, in: ModelContext(store)).count == 2)
      try slot.move(to: next, in: context)
      let reader = ModelContext(store)
      let rows = try DayEntry.records(on: next, in: reader)
      #expect(rows.count == 1)
      #expect(rows.first?.body == "note")
      #expect(rows.first?.doodles.count == 3)
      #expect(rows.first?.doodles.last?.drawingData == slot.data)
    } else {
      #expect(throws: Slot.PhotoError.self) { try slot.move(to: next, in: context) }
      #expect(try DayEntry.records(on: next, in: ModelContext(store)).count == 2)
      #expect(try DayEntry.records(on: day, in: ModelContext(store)).first?.drawingData == slot.data)
    }
  }

  @Test func aPromotionDuringMoveKeepsTheSecondPictureOnItsOriginalDay() throws {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let config = ModelConfiguration(url: folder.appending(path: "Journal.store"), cloudKitDatabase: .none)
    let store = try ModelContainer(for: DayEntry.self, DoodlePhoto.self, configurations: config)
    let context = store.mainContext
    let entry = DayEntry(body: "", calendarDate: day, drawingData: try drawing(kept))
    let second = try drawing(PhotoLink(role: .kept, ink: .white))
    #expect(entry.appendDoodle(drawingData: second, thumbnail20: nil, thumbnail200: nil))
    context.insert(entry)
    try context.save()
    let moving = Slot(date: day, entry: entry, index: 1)
    let other = ModelContext(store)
    let changed = try #require(try DayEntry.records(on: day, in: other).first)
    changed.removeDoodle(at: 0)
    try other.save()
    #expect(throws: Slot.PhotoError.self) { try moving.move(to: next, in: context) }
    let reader = ModelContext(store)
    #expect(try DayEntry.records(on: next, in: reader).isEmpty)
    #expect(try DayEntry.records(on: day, in: reader).first?.drawingData == second)
  }

  @Test func aFullTargetPreservesTheSource() throws {
    let store = try store()
    let slot = try first(store)
    let context = ModelContext(store)
    let target = DayEntry(body: "", calendarDate: next)
    context.insert(target)
    for _ in 0..<DayEntry.maxDoodlesPerDay {
      #expect(target.appendDoodle(drawingData: Data([1]), thumbnail20: nil, thumbnail200: nil))
    }
    try context.save()
    #expect(throws: Slot.PhotoError.self) { try slot.move(to: next, in: context) }
    #expect(try DayEntry.records(on: day, in: ModelContext(store)).first?.drawingData == slot.data)
  }
}
