import Foundation
import SwiftData
import Testing
@testable import Joodle

extension PhotoSafetyTests {
  @Test(arguments: [true, false])
  func anOverlappingFailureRequiresAFreshImport(paused: Bool) async throws {
    let store = try fixture.store()
    let deletion = mirrored()
    let first = UUID()
    let second = UUID()
    let id = fixture.kept.photoID
    try insert(id, in: store)
    preferences.updatePendingPhotos { $0[id] = PendingPhoto(noted: .distantPast, firstLook: .distantPast) }
    deletion.shouldReportSyncEvent(in: store, isImport: true, id: first)
    deletion.shouldReportSyncEvent(in: store, isImport: true, id: second)
    #expect(deletion.shouldReportSyncEvent(in: store, isImport: true, id: first, endDate: .now, succeeded: false))
    if paused {
      preferences.pauseCloudSync()
      preferences.resumeCloudSync(sharedValue: true)
      #expect(deletion.cleanupAfterImport(in: store) == nil)
      #expect(try fixture.photos(store).count == 1)
    }
    #expect(deletion.cleanupAfterImport(in: store, id: second) == nil)
    #expect(try fixture.photos(store).count == 1)
    store.mainContext.insert(DayEntry(body: "", calendarDate: fixture.day, drawingData: try fixture.drawing(fixture.kept)))
    try store.mainContext.save()
    try await deletion.cleanupAfterImport(in: store)?.value
    #expect(try fixture.photos(store).count == 1)
    #expect(preferences.pendingPhotos.isEmpty)
  }

  @Test func aSuccessfulImportWhilePausedEndsTrackingWithoutAuthorizingDeletion() async throws {
    let store = try fixture.store()
    let deletion = mirrored()
    let id = fixture.kept.photoID
    try insert(id, in: store)
    preferences.updatePendingPhotos { $0[id] = PendingPhoto(noted: .distantPast, firstLook: .distantPast) }
    let first = UUID()
    #expect(deletion.shouldReportSyncEvent(in: store, isImport: false, id: UUID()))
    #expect(preferences.photoImports.current != nil)
    preferences.pauseCloudSync()
    #expect(!deletion.shouldReportSyncEvent(in: store, isImport: true, id: first))
    #expect(preferences.photoImports.current == nil)
    #expect(!deletion.shouldReportSyncEvent(in: store, isImport: true, id: first, endDate: .now, succeeded: true))
    #expect(preferences.photoImports.current != nil)
    #expect(try fixture.photos(store).count == 1)
    preferences.resumeCloudSync(sharedValue: true)
    try await deletion.cleanupAfterImport(in: store)?.value
    #expect(try fixture.photos(store).isEmpty)
  }

  @Test func aPartialImportCannotAuthorizeDeletion() async throws {
    let store = try fixture.store()
    let deletion = mirrored()
    let id = UUID()
    let first = UUID()
    let second = UUID()
    try insert(id, in: store)
    preferences.updatePendingPhotos { $0[id] = PendingPhoto(noted: .distantPast, firstLook: .distantPast) }
    deletion.shouldReportSyncEvent(in: store, isImport: true, id: first)
    deletion.shouldReportSyncEvent(in: store, isImport: true, id: second)
    #expect(deletion.cleanupAfterImport(in: store, id: first) == nil)
    #expect(try fixture.photos(store).count == 1)
    try await deletion.cleanupAfterImport(in: store, id: second)?.value
    #expect(try fixture.photos(store).isEmpty)
  }

  func insert(_ id: UUID, role: String = "kept", in store: ModelContainer) throws {
    store.mainContext.insert(DoodlePhoto(photoID: id, imageData: nil, createdAt: nil, role: role))
    try store.mainContext.save()
  }

  @Test func aCompleteImportUnderAnotherAccountRemovesOnlyNotedRowsOfKnownRoles() async throws {
    let store = try fixture.store()
    let deletion = mirrored()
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
    #expect(preferences.pendingPhotos[id] != nil)
    try insert(id, in: store)
    try insert(id, role: "traced", in: store)
    try insert(id, role: "future", in: store)
    let later = Date.now.addingTimeInterval(31 * 86_400)
    try await deletion.cleanupAfterImport(in: store, succeeded: false, now: later)?.value
    try deletion.deleteLateArrivals(in: store)
    #expect(try fixture.photos(store).count == 4)
    try await mirrored("B").cleanupAfterImport(in: store, now: later)?.value
    try await mirrored("B").cleanupAfterImport(in: store, now: later.addingTimeInterval(86_400))?.value
    #expect(try fixture.photos(store).compactMap(\.role).sorted() == ["future", "kept"])
    #expect(try fixture.photos(store).contains { $0.photoID == other.uuidString })
    #expect(preferences.pendingPhotos.isEmpty)
    try insert(id, in: store)
    try await deletion.cleanupAfterImport(in: store, now: later)?.value
    #expect(try fixture.photos(store).count == 3)
  }

  @Test func anImportForgetsOnlyPhotosThatHaveWaitedThirtyDays() async throws {
    let store = try fixture.store()
    let deletion = mirrored()
    let now = Date.now
    let held = UUID()
    let missing = UUID()
    let recent = UUID()
    let later = now.addingTimeInterval(1)
    let note = PendingPhoto(noted: now)
    preferences.updatePendingPhotos { $0 = [held: note, missing: note, recent: PendingPhoto(noted: later)] }
    try insert(held, in: store)
    let month = now.addingTimeInterval(30 * 86_400)
    try await deletion.cleanupAfterImport(in: store, now: month.addingTimeInterval(-1))?.value
    #expect(preferences.pendingPhotos.count == 3)
    #expect(try fixture.photos(store).count == 1)
    try await deletion.cleanupAfterImport(in: store, now: month)?.value
    #expect(preferences.pendingPhotos == [held: PendingPhoto(noted: now, firstLook: month), recent: PendingPhoto(noted: later)])
    #expect(try fixture.photos(store).count == 1)
    try await deletion.cleanupAfterImport(in: store, now: month.addingTimeInterval(86_400))?.value
    #expect(preferences.pendingPhotos.isEmpty)
  }

  @Test func deletingTracesLeavesAReplacedKeptPhotoUntilItsSecondCheck() async throws {
    let store = try fixture.store()
    let deletion = mirrored()
    let slot = try fixture.first(store)
    let bytes = try #require(slot.data)
    var link = try #require(slot.photo)
    link.role = .traced
    _ = try slot.save(paths: [fixture.line], photo: link, in: store, traces: deletion)
    try await deletion.cleanupAfterImport(in: store)?.value
    let pending = preferences.pendingPhotos
    try deletion.deleteAll(in: store)
    #expect(try fixture.photos(store).map(\.role) == ["kept"])
    #expect(preferences.pendingPhotos == pending)
    let later = Date.now.addingTimeInterval(30 * 86_400)
    try await deletion.cleanupAfterImport(in: store, now: later)?.value
    #expect(try DoodlePhoto.resolve(bytes, in: ModelContext(store)) != nil)
    try await deletion.cleanupAfterImport(in: store, now: later.addingTimeInterval(86_400))?.value
    #expect(try fixture.photos(store).isEmpty)
  }

  @Test(arguments: [true, false], [true, false])
  func deletingTracesLeavesKeptPhotosAndTheirRemovalDatesAlone(imported: Bool, restored: Bool) async throws {
    let store = try fixture.store()
    let deletion = mirrored()
    let slot = try fixture.first(store)
    let bytes = try #require(slot.data)
    let id = try #require(slot.photo?.photoID)
    let jpeg = try #require(try DoodlePhoto.resolve(bytes, in: store.mainContext)?.imageData)
    if !restored {
      try store.mainContext.delete(model: DoodlePhoto.self)
      try store.mainContext.save()
    }
    try slot.deleteDoodle(in: store, traces: deletion)
    #expect(try fixture.photos(store).isEmpty)
    if imported { try await deletion.cleanupAfterImport(in: store)?.value }
    let pending = preferences.pendingPhotos
    try deletion.deleteAll(in: store)
    try await deletion.cleanupAfterImport(in: store)?.value
    #expect(preferences.pendingPhotos == pending)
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
    #expect(try fixture.photos(store).count == 1)
    try await deletion.cleanupAfterImport(in: store, now: later.addingTimeInterval(86_400))?.value
    #expect(try fixture.photos(store).count == (restored ? 1 : 0))
  }

  enum Day: CaseIterable {
    case first, extra, note, emptyBytes, emptyList, damagedLines, damagedExtras, fourDoodles
  }

  @Test(arguments: Day.allCases)
  func aDamagedDayDefersTheNextScanForADayAndAnEmptyDrawingDoesNot(day: Day) async throws {
    let store = try fixture.store()
    let deletion = mirrored()
    let id = fixture.kept.photoID
    preferences.updatePendingPhotos { $0[id] = PendingPhoto(noted: .distantPast, firstLook: .distantPast) }
    try insert(id, in: store)
    let entry = DayEntry(body: "note", calendarDate: fixture.day)
    let bytes = try fixture.drawing(fixture.kept)
    let lines = try JSONEncoder().encode([fixture.line])
    switch day {
    case .first: entry.drawingData = bytes
    case .extra: entry.setDoodles([Doodle(drawingData: lines), Doodle(drawingData: bytes)])
    case .note: break
    case .emptyBytes: entry.drawingData = Data()
    case .emptyList: entry.drawingData = Data("[]".utf8)
    case .damagedLines: entry.drawingData = Data("[{".utf8)
    case .damagedExtras: entry.extraDoodlesData = Data("x".utf8)
    case .fourDoodles:
      entry.extraDoodlesData = try JSONEncoder().encode((0..<4).map { _ in Doodle(drawingData: lines) })
    }
    store.mainContext.insert(entry)
    try store.mainContext.save()
    let now = Date.now
    try await deletion.cleanupAfterImport(in: store, now: now)?.value
    let linked = day == .first || day == .extra
    let unreadable = day == .damagedLines || day == .damagedExtras || day == .fourDoodles
    #expect(try fixture.photos(store).count == (linked || unreadable ? 1 : 0))
    #expect(preferences.pendingPhotos[id]?.firstLook == (unreadable ? now : nil))
    store.mainContext.delete(entry)
    try store.mainContext.save()
    #expect(deletion.cleanupAfterImport(in: store, now: now.addingTimeInterval(86_399)) == nil)
    try await deletion.cleanupAfterImport(in: store, now: now.addingTimeInterval(86_400))?.value
    #expect(try fixture.photos(store).count == (linked ? 1 : 0))
    #expect(preferences.pendingPhotos.isEmpty)
  }
}
