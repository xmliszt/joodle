import SwiftUI
import Testing

@testable import Joodle

@MainActor
struct CanvasPhotoTests {
  let position = PhotoPosition(zoom: 2, rotation: .degrees(22), offset: CGSize(width: 1, height: 4))

  private func result(
    _ stop: PhotoStop, lines: Bool = true, enabled: Bool = true, existing: CanvasPhoto? = nil,
    replacement: UIImage? = nil
  ) -> CanvasPhoto? {
    CanvasPhoto.result(hasLines: lines, image: replacement ?? existing?.image ?? UIImage(),
                       position: position, stop: stop, ink: .white,
                       enabled: enabled, existing: existing)
  }

  @Test func neverKeepsAnEmptyDrawing() {
    for stop in PhotoStop.allCases { #expect(result(stop, lines: false) == nil) }
  }

  @Test func savesOnlyThePulledPhotoInColorAndRecallsBothGuidesAsPaper() throws {
    for stop in [PhotoStop.paper, .tracing] {
      let guide = try #require(result(stop))
      #expect(guide.stop == .paper)
      #expect(guide.position == position)
    }
    let kept = try #require(result(.kept))
    guard case .kept(.white) = kept.role else { Issue.record("Missing white ink"); return }
    #expect(kept.position == position)
  }

  @Test func disabledAllowsOnlyExistingFinishedPhotos() {
    #expect(result(.tracing, enabled: false) == nil)
    #expect(result(.kept, enabled: false) == nil)
    #expect(result(.kept, enabled: false, existing: result(.kept))?.stop == .kept)
    #expect(result(.kept, enabled: false, existing: result(.kept), replacement: UIImage()) == nil)
    #expect(result(.tracing, enabled: false, existing: result(.kept)) == nil)
    #expect(result(.kept, enabled: false, existing: result(.tracing)) == nil)
    #expect(result(.tracing, enabled: false, existing: result(.paper)) == nil)
  }

  @Test func deletingGuidesKeepsFinishedPhotosWithIdenticalLines() {
    let store = MemoryCanvasPhotoStore()
    let date = CalendarDate(year: 2026, month: 12, day: 30)
    let bytes = Data([1])
    let entry = DayEntry(body: "", calendarDate: date, drawingData: bytes)
    entry.appendDoodle(drawingData: bytes, thumbnail20: nil, thumbnail200: nil)
    let first = DayEntry.DrawingSlot(date: date, entry: entry, index: 0)
    let second = DayEntry.DrawingSlot(date: date, entry: entry, index: 1)
    let ids = entry.doodles.map(\.id)
    store.save(lines: bytes, photo: result(.kept), to: first) { _ in first }
    #expect(!store.hasTracingPhotos)
    store.save(lines: bytes, photo: result(.tracing), to: second) { _ in second }
    #expect(store.hasTracingPhotos)
    #expect(store.load(second, doodles: ids)?.stop == .paper)
    store.deleteTracingPhotos()
    #expect(!store.hasTracingPhotos)
    #expect(store.load(first, doodles: ids)?.stop == .kept)
    #expect(store.load(second, doodles: ids) == nil)
    entry.drawingData = Data([2])
    #expect(store.load(.init(date: date, entry: entry, index: 0), doodles: ids) == nil)
  }

  @Test func aFailedWriteLeavesThePreviousPhotoInPlace() throws {
    let store = MemoryCanvasPhotoStore()
    let date = CalendarDate(year: 2026, month: 12, day: 30)
    let bytes = Data([1])
    let entry = DayEntry(body: "", calendarDate: date, drawingData: bytes)
    let slot = DayEntry.DrawingSlot(date: date, entry: entry, index: 0)
    let ids = entry.doodles.map(\.id)
    store.save(lines: bytes, photo: result(.kept), to: slot) { _ in slot }
    let rejected = store.save(lines: bytes, photo: result(.tracing), to: slot) { _ in nil }
    #expect(rejected == nil)
    #expect(store.load(slot, doodles: ids)?.stop == .kept)
    #expect(throws: CocoaError.self) {
      try store.save(lines: bytes, photo: nil, to: slot) { _ in throw CocoaError(.fileWriteUnknown) }
    }
    #expect(store.load(slot, doodles: ids)?.stop == .kept)
    store.save(lines: bytes, photo: nil, to: slot) { _ in slot }
    #expect(store.load(slot, doodles: ids) == nil)
  }

  @Test func aPromotedCopyCannotInheritTheRemovedPhoto() {
    let store = MemoryCanvasPhotoStore()
    let date = CalendarDate(year: 2026, month: 12, day: 30)
    let bytes = Data([1])
    let entry = DayEntry(body: "", calendarDate: date, drawingData: bytes)
    entry.appendDoodle(drawingData: bytes, thumbnail20: nil, thumbnail200: nil)
    for index in 0...1 {
      let slot = DayEntry.DrawingSlot(date: date, entry: entry, index: index)
      store.save(lines: bytes, photo: result(index == 0 ? .kept : .tracing), to: slot) { _ in slot }
    }
    entry.removeDoodle(at: 0)
    let promoted = DayEntry.DrawingSlot(date: date, entry: entry, index: 0)
    #expect(store.load(promoted, doodles: entry.doodles.map(\.id)) == nil)
  }
}
