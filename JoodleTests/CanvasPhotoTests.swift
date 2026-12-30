import SwiftData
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
    store.save(lines: bytes, photo: result(.kept), to: first) { _ in first }
    #expect(!store.hasTracingPhotos)
    store.save(lines: bytes, photo: result(.tracing), to: second) { _ in second }
    #expect(store.hasTracingPhotos)
    #expect(store.load(second)?.stop == .paper)
    store.deleteTracingPhotos()
    #expect(!store.hasTracingPhotos)
    #expect(store.load(first)?.stop == .kept)
    #expect(store.load(second) == nil)
    entry.drawingData = Data([2])
    #expect(store.load(.init(date: date, entry: entry, index: 0)) == nil)
  }

  @Test func aFailedWriteLeavesThePreviousPhotoInPlace() throws {
    let store = MemoryCanvasPhotoStore()
    let date = CalendarDate(year: 2026, month: 12, day: 30)
    let bytes = Data([1])
    let entry = DayEntry(body: "", calendarDate: date, drawingData: bytes)
    let slot = DayEntry.DrawingSlot(date: date, entry: entry, index: 0)
    store.save(lines: bytes, photo: result(.kept), to: slot) { _ in slot }
    let rejected = store.save(lines: bytes, photo: result(.tracing), to: slot) { _ in nil }
    #expect(rejected == nil)
    #expect(store.load(slot)?.stop == .kept)
    #expect(throws: CocoaError.self) {
      try store.save(lines: bytes, photo: nil, to: slot) { _ in throw CocoaError(.fileWriteUnknown) }
    }
    #expect(store.load(slot)?.stop == .kept)
    store.save(lines: bytes, photo: nil, to: slot) { _ in slot }
    #expect(store.load(slot) == nil)
  }

  @Test(arguments: [0, 1])
  func deletingEitherCopyPreservesTheOtherPhoto(index: Int) throws {
    let store = MemoryCanvasPhotoStore()
    let date = CalendarDate(year: 2026, month: 12, day: 30)
    let bytes = Data([1])
    let entry = DayEntry(body: "", calendarDate: date, drawingData: bytes)
    entry.appendDoodle(drawingData: bytes, thumbnail20: nil, thumbnail200: nil)
    for i in 0...1 {
      let slot = DayEntry.DrawingSlot(date: date, entry: entry, index: i)
      store.save(lines: bytes, photo: result(i == 0 ? .kept : .tracing), to: slot) { _ in slot }
    }
    let removal = try #require(CanvasPhotoRemoval(entry, index: index))
    entry.removeDoodle(at: index)
    store.didRemove(removal, movedTo: nil)
    let survivor = DayEntry.DrawingSlot(date: date, entry: entry, index: 0)
    #expect(store.load(survivor)?.stop == (index == 0 ? .paper : .kept))
  }

  @Test func aMoveTransfersThePhotoWithoutLeavingItOnAnIdenticalPhotoFreeDrawing() throws {
    let store = MemoryCanvasPhotoStore()
    let date = CalendarDate(year: 2026, month: 12, day: 30)
    let bytes = Data([1])
    let entry = DayEntry(body: "", calendarDate: date, drawingData: bytes)
    entry.appendDoodle(drawingData: bytes, thumbnail20: nil, thumbnail200: nil)
    let slot = DayEntry.DrawingSlot(date: date, entry: entry, index: 0)
    store.save(lines: bytes, photo: result(.kept), to: slot) { _ in slot }
    let removal = try #require(CanvasPhotoRemoval(entry, index: 0))
    let next = CalendarDate(year: 2026, month: 12, day: 31)
    let other = DayEntry(body: "", calendarDate: next, drawingData: bytes)
    let destination = DayEntry.DrawingSlot(date: next, entry: other, index: 0)
    entry.removeDoodle(at: 0)
    store.didRemove(removal, movedTo: destination)
    #expect(store.load(.init(date: date, entry: entry, index: 0)) == nil)
    #expect(store.load(destination)?.stop == .kept)
  }

  @Test func rejectsChangedPhotosAndLinesBeforeEditingInAnIsolatedContext() throws {
    let config = ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
    let context = ModelContext(try ModelContainer(for: DayEntry.self, configurations: config))
    let store = MemoryCanvasPhotoStore()
    let date = CalendarDate(year: 2026, month: 12, day: 30)
    let entry = DayEntry(body: "", calendarDate: date, drawingData: Data([1]))
    context.insert(entry)
    try context.save()
    let slot = DayEntry.DrawingSlot(date: date, entry: entry, index: 0)
    let photo = result(.tracing)
    store.save(lines: slot.data, photo: photo, to: slot) { _ in slot }
    #expect(try store.writer(for: slot, expecting: nil, in: context) == nil)
    let writer = try #require(try store.writer(for: slot, expecting: photo, in: context))
    let pending = try #require(try slot.moveSource(in: writer))
    pending.drawingData = Data([2])
    #expect(!context.hasChanges && entry.drawingData == Data([1]))
    entry.drawingData = Data([3])
    try context.save()
    #expect(try store.writer(for: slot, expecting: photo, in: context) == nil)
  }

  @Test func deletesAllDuplicateRowsWithoutMovingPhotosOnRejectedEdits() {
    let store = MemoryCanvasPhotoStore()
    let date = CalendarDate(year: 2026, month: 12, day: 30)
    let entries = (0...1).map { _ in DayEntry(body: "", calendarDate: date, drawingData: Data([1])) }
    for entry in entries {
      let slot = DayEntry.DrawingSlot(date: date, entry: entry, index: 0)
      store.save(lines: slot.data, photo: result(.tracing), to: slot) { _ in slot }
      entry.extraDoodlesData = Data([255])
      #expect(CanvasPhotoRemoval(entry, index: 0) == nil)
      #expect(store.load(slot)?.stop == .paper)
    }
    store.didDeleteEntries(Set(entries.map(\.persistentModelID)))
    #expect(!store.hasTracingPhotos)
  }
}
