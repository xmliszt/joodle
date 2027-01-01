import SwiftData
import Testing
import UIKit
@testable import Joodle

@MainActor
struct DayMergeRestoreTests {
  @Test(arguments: [false, true])
  func cleanupAfterRestoreLeavesEditableDaysWithinTheFreeLimit(secondRestore: Bool) throws {
    let manager = BackupManager.shared
    let limit = SubscriptionManager.baseFreeJoodlesAllowed
    let original = try (1..<limit).map { day in
      let date = CalendarDate(year: 2026, month: 1, day: day)
      let row = DayEntry(body: "", calendarDate: date, drawingData: Data([UInt8(day)]))
      row.createdAt = try #require(DayEntry.stringToDate(date.dateString))
      return row
    }
    let url = URL.temporaryDirectory.appending(path: UUID().uuidString + ".json")
    defer { try? FileManager.default.removeItem(at: url) }
    try manager.serializeEntries(original, moods: []).write(to: url)
    func restore() throws -> ModelContainer {
      let config = ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
      let store = try ModelContainer(for: DayEntry.self, DayMood.self, DoodlePhoto.self, configurations: config)
      let plan = try manager.prepareRestore(from: url, into: store)
      _ = try manager.restoreBackup(plan, into: store)
      return store
    }
    let stores = try secondRestore ? [restore(), restore()] : [restore()]
    let keys = try stores.enumerated().map { index, store in
      let rows = try store.mainContext.fetch(SubscriptionManager.drawnDays)
      try #require(rows.count == original.count)
      for (row, old) in zip(rows, original) {
        #expect((1...1799).contains(row.createdAt.timeIntervalSince(old.createdAt)))
        row.createdAt = old.createdAt.addingTimeInterval(Double(index + 1))
      }
      try store.mainContext.save()
      return rows.map(\.createdAt)
    }
    for (index, store) in stores.enumerated() {
      let writer = ModelContext(store)
      let peer = secondRestore ? keys[1 - index] : original.map(\.createdAt)
      for (i, remote) in original.enumerated() {
        let copy = DayEntry(body: remote.body, calendarDate: try #require(remote.calendarDate), drawingData: remote.drawingData)
        copy.createdAt = peer[i]
        writer.insert(copy)
      }
      try writer.save()
      #expect(try writer.fetchCount(SubscriptionManager.drawnDays) >= limit)
      let context = ModelContext(store)
      let result = DuplicateEntryCleanup.shared.forceCleanupDuplicates(modelContext: context)
      #expect(result.deleted == original.count)
      let days = try context.fetch(SubscriptionManager.drawnDays)
      try #require(days.map(\.dateString) == original.map(\.dateString))
      #expect(days.map(\.createdAt) == (secondRestore ? keys[0] : original.map(\.createdAt)))
      #expect(days.count < limit && SubscriptionManager.canEditDay(days[limit - 2], in: days, limit: limit))
      func slot(_ i: Int) throws -> DayEntry.DrawingSlot {
        DayEntry.DrawingSlot(date: try #require(days[i].calendarDate), entry: days[i], index: 0)
      }
      let key = days[0].createdAt
      _ = try slot(0).save(Data([9]), in: context)
      _ = try slot(1).save(nil, in: context)
      try slot(2).move(to: "2026-01-31", in: context)
      let saved = try ModelContext(store).fetch(SubscriptionManager.drawnDays)
      #expect(saved.first?.createdAt == key && saved.first?.drawingData == Data([9]))
      #expect(saved.map(\.dateString) == [days[0].dateString] + original.dropFirst(3).map(\.dateString) + ["2026-01-31"])
      #expect(saved.last?.drawingData == Data([3]))
    }
  }

  @Test func yearWidgetCanDecodeThePrimaryPictureAfterMerging() throws {
    let fixture = DoodlePhotoTests()
    let drawing = DayEntry(body: "", calendarDate: fixture.day, drawingData: Data([1]))
    drawing.drawingThumbnail20 = try DoodlePhotoJPEG(square: fixture.square(20)).data
    drawing.drawingThumbnail200 = Data([2])
    let note = DayEntry(body: "Hi", calendarDate: fixture.day)
    let context = ModelContext(try fixture.store())
    context.insert(note)
    context.insert(drawing)
    #expect(DayEntry.mergeSelectedDuplicates([note, drawing], in: context))
    let snapshot = WidgetHelper.EntrySnapshot(drawing)
    let image = UIImage(data: try #require(snapshot.thumbnail))?.cgImage
    #expect(image?.width == 20)
    let empty = DayEntry(body: "", calendarDate: fixture.day)
    DayEntry.mergeDoodles(from: drawing, into: empty)
    #expect(empty.drawingThumbnail20 == snapshot.thumbnail && empty.drawingThumbnail200 == Data([2]))
  }

  @Test(arguments: [true, false])
  func aRestoredTracingKeepsTheImportedPhotoInEitherLocalOrder(importWins: Bool) throws {
    let fixture = DoodlePhotoTests()
    let manager = BackupManager.shared
    let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let original = try fixture.store()
    let link = PhotoLink(role: .traced)
    let jpeg = try DoodlePhotoJPEG(square: fixture.square(12)).data
    let line = PathData(points: [CGPoint(x: 0.039127528726560667, y: 16), CGPoint(x: 31, y: 16)])
    let ink = try fixture.drawing(link, lines: [line])
    let row = DayEntry(body: "", calendarDate: fixture.day, drawingData: ink)
    let noon = try #require(DayEntry.stringToDate(row.dateString))
    row.createdAt = noon.addingTimeInterval(importWins ? 1 : 3)
    func addPhoto(to context: ModelContext) {
      context.insert(DoodlePhoto(photoID: link.photoID, imageData: jpeg, createdAt: .now, role: "traced"))
    }
    original.mainContext.insert(row)
    addPhoto(to: original.mainContext)
    try original.mainContext.save()
    let file = try #require(try manager.writeBackup([row], moods: [], to: directory)).url
    let config = ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
    let restored = try ModelContainer(for: DayEntry.self, DayMood.self, DoodlePhoto.self, configurations: config)
    let plan = try manager.prepareRestore(from: file, into: restored)
    _ = try manager.restoreBackup(plan, into: restored)
    let copy = try #require(try restored.mainContext.fetch(FetchDescriptor<DayEntry>()).first)
    copy.createdAt = noon.addingTimeInterval(2)
    let plain = try #require(copy.drawingData)
    #expect(PhotoLink.read(plain) == nil && plain != ink)
    try restored.mainContext.save()
    for (store, bytes, key) in [(original, plain, copy.createdAt), (restored, ink, row.createdAt)] {
      let context = store.mainContext
      let imported = DayEntry(body: "", calendarDate: fixture.day, drawingData: bytes)
      imported.createdAt = key
      context.insert(imported)
      if store === restored { addPhoto(to: context) }
      try context.save()
      let result = DuplicateEntryCleanup.shared.forceCleanupDuplicates(modelContext: context)
      #expect(result.deleted == 1)
      let reader = ModelContext(store)
      let saved = try #require(try DayEntry.records(on: fixture.day, in: reader).first)
      #expect(saved.createdAt == noon.addingTimeInterval(importWins ? 1 : 2))
      #expect(saved.drawingBytes == [ink])
      let drawing = try #require(saved.drawingData)
      #expect(try DoodlePhoto.resolve(drawing, in: reader, editing: true)?.imageData == jpeg)
    }
  }

  @Test func fourPairsOfIdenticalRowsUseFourFreeDays() throws {
    let context = ModelContext(try DoodlePhotoTests().store())
    for day in 1...4 {
      let date = CalendarDate(year: 2026, month: 1, day: day)
      for _ in 0..<2 {
        let row = DayEntry(body: "", calendarDate: date, drawingData: Data([1]))
        row.createdAt = try #require(DayEntry.stringToDate(date.dateString))
        context.insert(row)
      }
    }
    context.insert(DayEntry(body: "Note", calendarDate: "2026-01-05"))
    try context.save()
    let days = try context.fetch(SubscriptionManager.drawnDays)
    try #require(days.count == 8)
    let manager = SubscriptionManager.shared
    let entries = try context.fetch(FetchDescriptor<DayEntry>())
    #expect(manager.totalJoodleCount(from: entries) == 4)
    #expect(manager.fetchTotalJoodleCount(in: context) == 4)
    #expect(SubscriptionManager.canEditDay(days[7], in: days, limit: 4))
    #expect(!SubscriptionManager.canEditDay(days[7], in: days, limit: 3))
    let next: CalendarDate = "2026-01-06"
    _ = try OnboardingViewModel.persistDrawing(Data([2]), context: context, date: next, premium: false, limit: 7)
    #expect(try DayEntry.records(on: next, in: context).count == 1)
  }
}
