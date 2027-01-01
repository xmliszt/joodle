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

  @Test(arguments: [true, false])
  func aNewEditRevokesAnEarlierRemovalOfTheSamePhoto(replace: Bool) async throws {
    let store = try fixture.store()
    let deletion = mirrored()
    let account = try #require(deletion.account())
    let slot = try fixture.first(store)
    var link = try #require(slot.photo)
    preferences[pendingPhotos: account][link.photoID] = .now
    try await deletion.deleteAll(in: store, now: Date.now.addingTimeInterval(60))?.value
    #expect(preferences[pendingPhotos: account][link.photoID] != nil)
    link.radians += 1
    let jpeg = try DoodlePhotoJPEG(square: fixture.square(8))
    _ = try slot.save(paths: [fixture.line], photo: link, newImage: replace ? jpeg : nil, in: store, traces: deletion)
    #expect((preferences[pendingPhotos: account][link.photoID] != nil) == replace)
    try await deletion.cleanupAfterImport(in: store)?.value
    #expect(try fixture.photos(store).count == (replace ? 2 : 1))
  }

  @Test func aSecondPurgeIncludesReplacementsAfterAClockCorrection() async throws {
    let store = try fixture.store()
    let deletion = mirrored()
    let slot = try fixture.first(store)
    try deletion.deleteAll(in: store, now: Date.now.addingTimeInterval(3600))
    let saved = try #require(try slot.save(paths: [fixture.line], photo: fixture.kept,
      newImage: DoodlePhotoJPEG(square: fixture.square(8)), in: store, traces: deletion))
    try deletion.deleteAll(in: store)
    #expect(try fixture.photos(store).count == 2)
    try await deletion.cleanupAfterImport(in: store)?.value
    #expect(try fixture.photos(store).map(\.photoID) == [saved.photo?.photoID.uuidString])
  }

  @Test func aPartialImportCannotAuthorizeDeletion() async throws {
    let store = try fixture.store()
    let deletion = mirrored()
    let account = try #require(deletion.account())
    let id = UUID()
    let first = UUID()
    let second = UUID()
    try insert(id, in: store)
    preferences[pendingPhotos: account][id] = .now
    #expect(deletion.cleanupAfterImport(in: store) == nil)
    deletion.beginImport(first)
    deletion.beginImport(second)
    #expect(preferences.photoImports.completed == nil)
    try await deletion.deleteAll(in: store)?.value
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

  @Test(arguments: [true, false])
  func deletingTracesIncludesWaitingKeptRowsOnceAnImportHasCompleted(imported: Bool) async throws {
    let store = try fixture.store()
    let deletion = mirrored()
    let account = try #require(deletion.account())
    let slot = try fixture.first(store)
    let old = try #require(slot.photo?.photoID)
    let saved = try #require(try slot.save(paths: [fixture.line], photo: fixture.kept,
                                           newImage: DoodlePhotoJPEG(square: fixture.square(8)), in: store, traces: deletion))
    let linked = try #require(saved.photo?.photoID)
    preferences[pendingPhotos: account][linked] = .now
    try insert(UUID(), role: "traced", in: store)
    if imported { #expect(deletion.cleanupAfterImport(in: store) == nil) }
    try await deletion.deleteAll(in: store)?.value
    if !imported {
      #expect(try fixture.photos(store).count == 2)
      #expect(preferences[pendingPhotos: account][old] != nil)
      try await deletion.cleanupAfterImport(in: store)?.value
    }
    #expect(try fixture.photos(store).map(\.photoID) == [linked.uuidString])
    #expect(preferences[pendingPhotos: account].isEmpty)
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
