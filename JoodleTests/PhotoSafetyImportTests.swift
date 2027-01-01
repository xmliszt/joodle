import Foundation
import SwiftData
import Testing
@testable import Joodle

extension PhotoSafetyTests {
  @Test(arguments: [true, false])
  func anOverlappingFailureRequiresAFreshImport(paused: Bool) async throws {
    let store = try fixture.store()
    let deletion = mirrored()
    let account = try #require(deletion.account())
    let first = UUID()
    let second = UUID()
    let id = fixture.kept.photoID
    try insert(id, in: store)
    preferences[pendingPhotos: account][id] = .distantPast
    deletion.beginImport(first)
    deletion.beginImport(second)
    #expect(deletion.cleanupAfterImport(in: store, id: first, succeeded: false) == nil)
    if paused {
      preferences.pauseCloudSync()
      preferences.resumeCloudSync(sharedValue: true)
      try await deletion.cleanupAfterImport(in: store)?.value
      #expect(try fixture.photos(store).isEmpty)
      return
    }
    #expect(deletion.cleanupAfterImport(in: store, id: second) == nil)
    #expect(try fixture.photos(store).count == 1)
    store.mainContext.insert(DayEntry(body: "", calendarDate: fixture.day, drawingData: try fixture.drawing(fixture.kept)))
    try store.mainContext.save()
    try await deletion.cleanupAfterImport(in: store)?.value
    #expect(try fixture.photos(store).count == 1)
    #expect(preferences[pendingPhotos: account].isEmpty)
  }

  @Test func aPartialImportCannotAuthorizeDeletion() async throws {
    let store = try fixture.store()
    let deletion = mirrored()
    let account = try #require(deletion.account())
    let id = UUID()
    let first = UUID()
    let second = UUID()
    try insert(id, in: store)
    preferences[pendingPhotos: account][id] = .distantPast
    deletion.beginImport(first)
    deletion.beginImport(second)
    #expect(preferences.photoImports.completed == nil)
    #expect(deletion.cleanupAfterImport(in: store, id: first) == nil)
    #expect(try fixture.photos(store).count == 1)
    try await deletion.cleanupAfterImport(in: store, id: second)?.value
    #expect(try fixture.photos(store).isEmpty)
  }

  func insert(_ id: UUID, role: String = "kept", in store: ModelContainer) throws {
    store.mainContext.insert(DoodlePhoto(photoID: id, imageData: nil, createdAt: nil, role: role))
    try store.mainContext.save()
  }

  @Test func onlyAnImportOfTheDeletingAccountRemovesTheLateJPEG() async throws {
    let store = try fixture.store()
    let deletion = mirrored()
    let account = try #require(deletion.account())
    let id = fixture.kept.photoID
    let entry = DayEntry(body: "", calendarDate: fixture.day, drawingData: try fixture.drawing(fixture.kept))
    store.mainContext.insert(entry)
    try store.mainContext.save()
    let slot = DayEntry.DrawingSlot(date: fixture.day, entry: entry, index: 0)
    try slot.deleteDoodle(in: store, traces: deletion)
    #expect(try fixture.photos(store).isEmpty)
    let other = UUID()
    try insert(other, in: store)
    try await deletion.cleanupAfterImport(in: store)?.value
    #expect(preferences[pendingPhotos: account][id] != nil)
    try insert(id, in: store)
    try insert(id, role: "traced", in: store)
    try insert(id, role: "future", in: store)
    let later = Date.now.addingTimeInterval(31 * 86_400)
    try await mirrored("B").cleanupAfterImport(in: store, now: later)?.value
    try await deletion.cleanupAfterImport(in: store, succeeded: false, now: later)?.value
    try deletion.deleteLateArrivals(in: store)
    #expect(try fixture.photos(store).count == 4)
    try await deletion.cleanupAfterImport(in: store, now: later)?.value
    #expect(try fixture.photos(store).compactMap(\.role).sorted() == ["future", "kept"])
    #expect(try fixture.photos(store).contains { $0.photoID == other.uuidString })
    #expect(preferences[pendingPhotos: account].isEmpty)
    try insert(id, in: store)
    try await deletion.cleanupAfterImport(in: store, now: later)?.value
    #expect(try fixture.photos(store).count == 3)
  }

  @Test func anImportForgetsOnlyPhotosThatHaveWaitedThirtyDays() async throws {
    let store = try fixture.store()
    let deletion = mirrored()
    let account = try #require(deletion.account())
    let now = Date.now
    let held = UUID()
    let missing = UUID()
    let recent = UUID()
    let later = now.addingTimeInterval(1)
    preferences[pendingPhotos: account] = [held: now, missing: now, recent: later]
    try insert(held, in: store)
    let month = now.addingTimeInterval(30 * 86_400)
    try await deletion.cleanupAfterImport(in: store, now: month.addingTimeInterval(-1))?.value
    #expect(preferences[pendingPhotos: account].count == 3)
    #expect(try fixture.photos(store).count == 1)
    try await deletion.cleanupAfterImport(in: store, now: month)?.value
    #expect(preferences[pendingPhotos: account] == [recent: later])
    #expect(try fixture.photos(store).isEmpty)
    try await deletion.cleanupAfterImport(in: store, now: month.addingTimeInterval(1))?.value
    #expect(preferences[pendingPhotos: account].isEmpty)
  }

  @Test(arguments: [true, false], [true, false])
  func deletingTracesLeavesKeptPhotosAndTheirRemovalDatesAlone(imported: Bool, restored: Bool) async throws {
    let store = try fixture.store()
    let deletion = mirrored()
    let account = try #require(deletion.account())
    let slot = try fixture.first(store)
    let bytes = try #require(slot.data)
    let id = try #require(slot.photo?.photoID)
    let jpeg = try #require(try DoodlePhoto.resolve(bytes, in: store.mainContext)?.imageData)
    try slot.deleteDoodle(in: store, traces: deletion)
    #expect(try fixture.photos(store).isEmpty)
    if imported { try await deletion.cleanupAfterImport(in: store)?.value }
    let pending = preferences[pendingPhotos: account]
    try deletion.deleteAll(in: store)
    try await deletion.cleanupAfterImport(in: store)?.value
    #expect(preferences[pendingPhotos: account] == pending)
    store.mainContext.insert(DoodlePhoto(photoID: id, imageData: jpeg, createdAt: .now, role: "kept"))
    try store.mainContext.save()
    try await deletion.cleanupAfterImport(in: store)?.value
    if restored {
      store.mainContext.insert(DayEntry(body: "", calendarDate: fixture.day, drawingData: bytes))
      try store.mainContext.save()
      #expect(try DoodlePhoto.resolve(bytes, in: ModelContext(store)) != nil)
    }
    let later = Date.now.addingTimeInterval(30 * 86_400)
    try await deletion.cleanupAfterImport(in: store, now: later)?.value
    try await deletion.cleanupAfterImport(in: store, now: later.addingTimeInterval(86_400))?.value
    #expect(try fixture.photos(store).count == (restored ? 1 : 0))
  }

  enum Day: CaseIterable { case first, extra, unreadableDrawing, unreadableExtras }

  @Test(arguments: Day.allCases)
  func aRestoredLinkCancelsDeletionAndAnUnreadableDayDefersIt(day: Day) async throws {
    let store = try fixture.store()
    let deletion = mirrored()
    let account = try #require(deletion.account())
    let id = fixture.kept.photoID
    preferences[pendingPhotos: account][id] = .distantPast
    try insert(id, in: store)
    let entry = DayEntry(body: "", calendarDate: fixture.day)
    let bytes = try fixture.drawing(fixture.kept)
    let lines = try JSONEncoder().encode([fixture.line])
    switch day {
    case .first: entry.drawingData = bytes
    case .extra: entry.setDoodles([Doodle(drawingData: lines), Doodle(drawingData: bytes)])
    case .unreadableDrawing: entry.drawingData = Data([0])
    case .unreadableExtras: entry.extraDoodlesData = Data([0])
    }
    store.mainContext.insert(entry)
    try store.mainContext.save()
    try await deletion.cleanupAfterImport(in: store)?.value
    #expect(try fixture.photos(store).count == 1)
    let readable = day == .first || day == .extra
    #expect(preferences[pendingPhotos: account].isEmpty == readable)
    store.mainContext.delete(entry)
    try store.mainContext.save()
    try await deletion.cleanupAfterImport(in: store)?.value
    #expect(try fixture.photos(store).count == (readable ? 1 : 0))
  }
}
