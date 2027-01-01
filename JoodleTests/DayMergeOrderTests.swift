import Foundation
import SwiftData
import Testing
@testable import Joodle

@MainActor
private enum Merge215 {
  static func score(_ entry: DayEntry) -> Int {
    let drawing = entry.drawingData?.isEmpty == false ? 200 : 0
    let text = entry.body.isEmpty ? 0 : 50 + min(entry.body.count, 50)
    return drawing + text + (entry.drawingThumbnail20 == nil ? 0 : 1) + (entry.drawingThumbnail200 == nil ? 0 : 1)
  }

  static func merge(_ rows: [DayEntry], in context: ModelContext) throws {
    let sorted = rows.sorted {
      score($0) == score($1) ? $0.persistentModelID < $1.persistentModelID : score($0) > score($1)
    }
    let target = try #require(sorted.first)
    for source in sorted.dropFirst() {
      if target.body.isEmpty { target.body = source.body }
      else if !source.body.isEmpty && target.body != source.body { target.body += "\n\n---\n\n" + source.body }
      var all = target.doodles
      for var doodle in source.doodles where all.count < 3 && !all.map(\.drawingData).contains(doodle.drawingData) {
        if all.contains(where: { $0.id == doodle.id }) { doodle.id = UUID() }
        all.append(doodle)
      }
      target.setDoodles(all)
      context.delete(source)
    }
    try context.save()
  }
}

@MainActor
struct DayMergeOrderTests {
  private let day = DoodlePhotoTests().day

  private typealias Row = (ink: [UInt8], note: String, seconds: Int)

  private func survivor(
    _ rows: [Row], legacy: Bool, reversed: Bool, late: Bool = false, firstHasPictures: Bool = false
  ) throws -> Int {
    let store = try DoodlePhotoTests().store()
    let context = store.mainContext
    let noon = try #require(DayEntry.stringToDate(day.dateString))
    var ids: [PersistentIdentifier: Int] = [:]
    let order = (reversed ? [1, 0] : [0, 1]) + rows.indices.dropFirst(2)
    for index in order {
      let row = rows[index]
      let entry = DayEntry(body: row.note, calendarDate: day)
      entry.createdAt = noon.addingTimeInterval(Double(row.seconds))
      let picture = firstHasPictures && index == 0 ? Data([7]) : nil
      entry.setDoodles(row.ink.map { Doodle(drawingData: Data([$0]), thumbnail20: picture, thumbnail200: picture) })
      context.insert(entry)
      try context.save()
      ids[entry.persistentModelID] = index
      guard index == order.last || (late && ids.count == 2) else { continue }
      let entries = try DayEntry.records(on: day, in: context)
      if legacy { try Merge215.merge(entries, in: context) }
      else { try #require(DayEntry.mergeSelectedDuplicates(entries, in: context)) }
    }
    let saved = try DayEntry.records(on: day, in: ModelContext(store))
    try #require(saved.count == 1)
    let index = try #require(ids[saved[0].persistentModelID])
    #expect(saved[0].createdAt == noon.addingTimeInterval(Double(rows[index].seconds)))
    #expect(Set(saved[0].drawingBytes) == Set(rows.flatMap(\.ink).map { Data([$0]) }))
    #expect(Set(saved[0].body.components(separatedBy: "\n\n---\n\n").filter { !$0.isEmpty }) ==
      Set(rows.map(\.note).filter { !$0.isEmpty }))
    return index
  }

  @Test(arguments: [false, true])
  func ownRowArrivesFirst(legacyFirst: Bool) throws {
    let pairs: [([UInt8], String, [UInt8], String)] = [
      ([2, 3], "", [1], "Hi"), ([2], "", [1], ""), ([2], "", [1], "Hi"),
      ([2], "Hi", [1], "Longer"), ([2], "Longer", [1], "Hi"), ([], "Abc", [], "Longer")
    ]
    for (a, x, b, y) in pairs {
      let mixed: [Row] = [(a, x, legacyFirst ? 0 : 42), (b, y, legacyFirst ? 42 : 0)]
      let old = try survivor(mixed, legacy: true, reversed: !legacyFirst)
      #expect(try survivor(mixed, legacy: false, reversed: legacyFirst) == old)
      let fresh: [Row] = [(a, x, legacyFirst ? 1 : 3), (b, y, 2)]
      let first = try survivor(fresh, legacy: false, reversed: false)
      #expect(try survivor(fresh, legacy: false, reversed: true) == first)
    }
  }

  @Test(arguments: [false, true])
  func lateDrawingKeepsTheSameRowUnlessJoinedNotesChangeTheScore(reversed: Bool) throws {
    for notes in [["", "", ""], ["A", "B", "CC"]] {
      let rows: [Row] = [([2], notes[0], 2), ([3], notes[1], 3), ([1], notes[2], 1)]
      let together = try survivor(rows, legacy: false, reversed: !reversed)
      let late = try survivor(rows, legacy: false, reversed: reversed, late: true)
      #expect((late == together) == notes[0].isEmpty)
      let old = try survivor(rows, legacy: true, reversed: !reversed)
      let oldLate = try survivor(rows, legacy: true, reversed: reversed, late: true)
      #expect(old != oldLate)
    }
  }

  @Test func changingOneRowBeforeMergingCanChangeTheSurvivor() throws {
    let first: Row = ([2], "", 1)
    for legacy in [true, false] {
      let before = try survivor([first, ([1], "", 2)], legacy: legacy, reversed: false)
      let added = try survivor([first, ([1, 3], "", 2)], legacy: legacy, reversed: true)
      let noted = try survivor([first, ([1], "Hi", 2)], legacy: legacy, reversed: true)
      #expect((before == added) == !legacy)
      #expect(before != noted)
    }
  }

  @Test(arguments: [true, false])
  func mixedVersionsCanDisagreeOnThumbnailsAndLocalOrder(reversed: Bool) throws {
    for pictures in [true, false] {
      let rows: [Row] = [([2], "A", 0), ([1], pictures ? "AB" : "B", 1)]
      let old = try survivor(rows, legacy: true, reversed: reversed, firstHasPictures: pictures)
      let other = try survivor(rows, legacy: true, reversed: !reversed, firstHasPictures: pictures)
      let new = try survivor(rows, legacy: false, reversed: reversed, firstHasPictures: pictures)
      #expect((old == other) == pictures)
      #expect((old != new) == (pictures || reversed))
    }
  }

  @Test func newRowsUseWholeSecondsAndCappedNotesDeferToTheKey() throws {
    let noon = try #require(DayEntry.stringToDate(day.dateString))
    let first = DayEntry(body: String(repeating: "a", count: 50), calendarDate: day, drawingData: Data())
    let second = DayEntry(body: String(repeating: "b", count: 51), createdAt: day.displayDate)
    for row in [first, second] {
      let offset = row.createdAt.timeIntervalSince(noon)
      #expect((1...1799).contains(offset) && offset.rounded() == offset)
    }
    first.createdAt = noon
    #expect(DayEntry.prefers(first, second))
    second.body = "A"
    first.body = ""
    #expect(first.contentScore == 0 && second.contentScore == 51)
    #expect(DayEntry.prefers(second, first))
    first.drawingData = Data([1])
    #expect(DayEntry.prefers(first, second))
  }
}
