import SwiftData
import SwiftUI
import Testing
@testable import Joodle

extension DoodlePhotoTests {
  @Test func filmIncludesEveryAvailablePhotoInDayAndSlotOrder() async throws {
    let store = try store()
    let first = try savedDrawing(.kept, color: [0, 0, 255], in: store)
    let second = try savedDrawing(.kept, color: [255, 0, 0], in: store)
    let third = try savedDrawing(.kept, color: [0, 255, 0], in: store)
    let missing = try savedDrawing(.kept, color: nil, in: store)
    let trace = try savedDrawing(.traced, color: [255, 0, 0], in: store)
    let context = ModelContext(store)
    context.insert(DoodlePhoto(photoID: kept.photoID, imageData: try DoodlePhotoJPEG(square: square(10)).data,
                               createdAt: .now, role: "traced"))
    let later = DayEntry(body: "", calendarDate: "2026-12-23", drawingData: missing)
    later.appendDoodle(drawingData: third, thumbnail20: nil, thumbnail200: nil)
    context.insert(later)
    let earlier = DayEntry(body: "", calendarDate: day, drawingData: trace)
    for data in [first, second] {
      earlier.appendDoodle(drawingData: data, thumbnail20: nil, thumbnail200: nil)
    }
    context.insert(earlier)
    context.insert(DayEntry(body: "", calendarDate: "2026-12-24", drawingData: try drawing(kept)))
    context.insert(DayEntry(body: "", calendarDate: "2026-12-25", drawingData: try JSONEncoder().encode([line])))
    context.insert(DayEntry(body: "", calendarDate: "2027-01-01", drawingData: third))
    try context.save()
    let month = PhotoRoll.month(year: 2026, month: 12)
    #expect(try await month.frames(in: store).map(\.drawing) == [first, second, third])
    let week = PhotoRoll.week(year: 2026, start: CalendarDate(year: 2026, month: 12, day: 26).displayDate)
    #expect(try await week.frames(in: store).map(\.drawing) == [third])
    context.insert(DoodlePhoto(photoID: kept.photoID, imageData: try DoodlePhotoJPEG(square: square(10)).data, createdAt: .now, role: "kept"))
    try context.save()
    #expect(try await month.frames(in: store).count == 4)
  }

  @Test(arguments: [36, 37, 93])
  func onlyAboveThirtySixDoesTheRollKeepTheFirstPhotoOfEachDay(count: Int) async throws {
    let store = try store()
    let first = try savedDrawing(.kept, color: [0, 0, 255], in: store)
    let other = try savedDrawing(.kept, color: [0, 255, 0], in: store)
    let context = ModelContext(store)
    for offset in stride(from: 0, to: count, by: 3) {
      let entry = DayEntry(body: "", calendarDate: CalendarDate(year: 2026, month: 12, day: offset / 3 + 1), drawingData: first)
      for _ in 1..<min(3, count - offset) {
        entry.appendDoodle(drawingData: other, thumbnail20: nil, thumbnail200: nil)
      }
      context.insert(entry)
    }
    try context.save()
    let month = PhotoRoll.month(year: 2026, month: 12)
    let candidates = try await month.frames(in: store)
    let frames = try month.selection(candidates, in: context)
    let expected = count == 36 ? Array(repeating: [first, other, other], count: 12).flatMap { $0 }
      : Array(repeating: first, count: (count + 2) / 3)
    #expect(frames.map(\.drawing) == expected)
    #expect(frames.map(\.date) == frames.map(\.date).sorted())
  }

  @Test(arguments: [36, 37], [true, false])
  func aBrokenFirstPhotoDoesNotHideLaterPhotosOrCountTowardTheLimit(count: Int, brokenLines: Bool) throws {
    let store = try store()
    let context = ModelContext(store)
    let valid = try savedDrawing(.kept, color: [0, 0, 255], in: store)
    let jpeg = try brokenLines ? DoodlePhotoJPEG(square: square(10)).data : Data([1])
    context.insert(DoodlePhoto(photoID: kept.photoID, imageData: jpeg, createdAt: .now, role: "kept"))
    try context.save()
    let link = String(decoding: try JSONEncoder().encode(kept), as: UTF8.self)
    let bad = try brokenLines ? Data(#"[{"photo":\#(link),"points":false}]"#.utf8) : drawing(kept)
    let month = PhotoRoll.month(year: 2026, month: 12)
    let frames = (0...count).map { index in
      let date = CalendarDate(year: 2026, month: 12, day: index / 3 + 1).displayDate
      return PhotoRoll.Frame(date: date, drawing: index == 0 ? bad : valid)
    }
    let chosen = try month.selection(frames, in: context)
    #expect(chosen.first?.drawing == valid)
    #expect(chosen.count == (count == 36 ? 36 : 13))
  }

  @Test(arguments: [
    (false, 1, 1, 1), (false, 3, 3, 1), (false, 6, 3, 2), (false, 8, 4, 2),
    (false, 9, 5, 2), (false, 14, 5, 3), (false, 15, 5, 3), (false, 18, 6, 3), (false, 21, 7, 3),
    (false, 31, 8, 4), (false, 36, 8, 5), (true, 1, 1, 1), (true, 3, 3, 1),
    (true, 7, 7, 1), (true, 12, 8, 2), (true, 14, 8, 2), (true, 21, 11, 2)
  ])
  func stripsFitAboveOrBesideTheWatermark(example: (week: Bool, count: Int, columns: Int, rows: Int)) {
    let layout = PhotoRoll.Layout(count: example.count, week: example.week)
    #expect(layout.columns == example.columns)
    #expect(layout.rows == example.rows)
    #expect(layout.margin == (example.week ? 80 : 60))
    let height = CGFloat(layout.rows) * FilmGauge.height * layout.scale + CGFloat(layout.rows - 1) * layout.gap
    #expect(layout.centerY - height / 2 >= 145)
    let last = example.count - (layout.rows - 1) * layout.columns
    if layout.margin + CGFloat(last) * layout.pitch > 665 {
      #expect(layout.centerY + height / 2 < (example.week ? 430 : 960))
    }
    if example.week && example.count == 12 { #expect(layout.side > 96) }
    if example.week && example.count == 1 { #expect(layout.side > 220) }
  }
}
