import Foundation
import SwiftData
import Testing
@testable import Joodle

extension PhotoSafetyTests {
  @Test func aDamagedDrawingWithTheSameIDStillProtectsThePhoto() throws {
    let store = try fixture.store()
    let slot = try fixture.first(store)
    let id = try #require(slot.photo?.photoID)
    let bytes = Data(#"[{"photo":{"photoID":"\#(id)","role":"kept"}},7]"#.utf8)
    store.mainContext.insert(DayEntry(body: "", calendarDate: "2026-12-21", drawingData: bytes))
    try store.mainContext.save()
    try slot.deleteDoodle(in: store, traces: mirrored())
    #expect(try fixture.photos(store).map(\.photoID) == [id.uuidString])
  }

  @Test(arguments: [true, false], [true, false])
  func aDayOrDoodleDeletedWhileAnotherDayIsUnreadableCanBeCleanedUpLater(wholeDay: Bool, extras: Bool) async throws {
    let store = try fixture.store()
    let deletion = mirrored()
    let slot = try fixture.first(store)
    let bad = DayEntry(body: "", calendarDate: "2025-01-01")
    if extras { bad.extraDoodlesData = Data("x".utf8) }
    else { bad.drawingData = Data("[{".utf8) }
    store.mainContext.insert(bad)
    try store.mainContext.save()
    if wholeDay {
      let entry = try #require(try DayEntry.records(on: fixture.day, in: store.mainContext).first)
      try entry.deleteAllForSameDate(in: store, traces: deletion)
    } else {
      try slot.deleteDoodle(in: store, traces: deletion)
    }
    #expect(try fixture.photos(store).count == 1)
    store.mainContext.delete(bad)
    try store.mainContext.save()
    let later = Date.now.addingTimeInterval(30 * 86_400)
    try await deletion.cleanupAfterImport(in: store, now: later)?.value
    try await deletion.cleanupAfterImport(in: store, now: later.addingTimeInterval(86_400))?.value
    #expect(try fixture.photos(store).isEmpty)
  }

  @Test func deletingADayWithAnUnknownPhotoRoleCannotRetireAKnownRow() throws {
    let store = try fixture.store()
    let id = UUID()
    try insert(id, in: store)
    let drawing = Data(#"[{"photo":{"photoID":"\#(id)","role":"future"}}]"#.utf8)
    let entry = DayEntry(body: "", calendarDate: fixture.day, drawingData: drawing)
    store.mainContext.insert(entry)
    try store.mainContext.save()
    try entry.deleteAllForSameDate(in: store, traces: mirrored())
    #expect(try fixture.photos(store).map(\.photoID) == [id.uuidString])
    #expect(preferences.pendingPhotos.isEmpty)
  }

  @Test(arguments: [true, false])
  func anImportOverlappingAQueuedRemovalCanBringBackThePhotoBeforeItsDay(alreadyImporting: Bool) async throws {
    let store = try fixture.store()
    let deletion = mirrored()
    let slot = try fixture.first(store)
    let bytes = try #require(slot.data)
    let id = try #require(slot.photo?.photoID)
    let jpeg = try #require(try DoodlePhoto.resolve(bytes, in: store.mainContext)?.imageData)
    try store.mainContext.delete(model: DoodlePhoto.self)
    try store.mainContext.save()
    let event = UUID()
    try fixture.holdingDeletion {
      if alreadyImporting { deletion.trackImport(in: store, isImport: true, id: event) }
      try slot.deleteDoodle(in: store, traces: deletion)
      if !alreadyImporting { deletion.trackImport(in: store, isImport: true, id: event) }
      store.mainContext.insert(DoodlePhoto(photoID: id, imageData: jpeg, createdAt: .now, role: "kept"))
      try store.mainContext.save()
      deletion.trackImport(in: store, isImport: true, id: event, endDate: .now, succeeded: true)
    }
    #expect(try fixture.photos(store).count == 1)
    store.mainContext.insert(DayEntry(body: "", calendarDate: fixture.day, drawingData: bytes))
    try store.mainContext.save()
    #expect(try DoodlePhoto.resolve(bytes, in: ModelContext(store))?.imageData == jpeg)
    #expect(preferences.pendingPhotos[id] != nil)
  }

  @Test(arguments: [true, false])
  func anImportCanMoveAPhotoWhileTheOldDayIsDeletedOrRedrawn(redraw: Bool) throws {
    let store = try fixture.store()
    let deletion = mirrored()
    let slot = try fixture.first(store)
    let id = try #require(slot.photo?.photoID)
    deletion.trackImport(in: store, isImport: true, id: UUID())
    if redraw {
      let lines = try JSONEncoder().encode([fixture.line])
      _ = try OnboardingViewModel.persistDrawing(lines, context: store.mainContext, date: fixture.day,
        premium: true, limit: 7, revisit: true, traces: deletion)
    } else {
      let entry = try #require(try DayEntry.records(on: fixture.day, in: store.mainContext).first)
      try entry.deleteAllForSameDate(in: store, traces: deletion)
    }
    let saved = try DayEntry.records(on: fixture.day, in: ModelContext(store))
    #expect(saved.count == (redraw ? 1 : 0))
    #expect(saved.first?.doodles.first?.drawingData != slot.data)
    #expect(try fixture.photos(store).map(\.photoID) == [id.uuidString])
    #expect(preferences.pendingPhotos[id] != nil)
  }

  enum Removal: CaseIterable { case day, doodle, photo }

  @Test(arguments: Removal.allCases, [true, false])
  func explicitRemovalDeletesNowAndAlsoCatchesALateCopy(action: Removal, arrived: Bool) async throws {
    let store = try fixture.store()
    let deletion = mirrored()
    let slot = try fixture.first(store)
    let id = try #require(slot.photo?.photoID)
    if !arrived {
      try store.mainContext.delete(model: DoodlePhoto.self)
      try store.mainContext.save()
    }
    switch action {
    case .day:
      let entry = try #require(try DayEntry.records(on: fixture.day, in: store.mainContext).first)
      try entry.deleteAllForSameDate(in: store, traces: deletion)
    case .doodle:
      try slot.deleteDoodle(in: store, traces: deletion)
    case .photo:
      _ = try slot.save(paths: [fixture.line], photo: nil, in: store, traces: deletion)
    }
    #expect(try fixture.photos(store).isEmpty)
    #expect(Set(preferences.pendingPhotos.keys) == [id])
    try insert(id, in: store)
    try await deletion.cleanupAfterImport(in: store)?.value
    #expect(try fixture.photos(store).count == 1)
    let later = Date.now.addingTimeInterval(30 * 86_400)
    try await deletion.cleanupAfterImport(in: store, now: later)?.value
    #expect(try fixture.photos(store).count == 1)
    try await deletion.cleanupAfterImport(in: store, now: later.addingTimeInterval(86_400))?.value
    #expect(try fixture.photos(store).isEmpty)
    #expect(preferences.pendingPhotos.isEmpty)
    let entries = try ModelContext(store).fetch(FetchDescriptor<DayEntry>())
    #expect(entries.count == (action == .photo ? 1 : 0))
  }

  @Test func deletingANoteWithoutAPhotoLeavesTheListUnwritten() throws {
    let store = try fixture.store()
    let deletion = mirrored()
    let entry = DayEntry(body: "note", calendarDate: fixture.day)
    store.mainContext.insert(entry)
    try store.mainContext.save()
    try entry.deleteAllForSameDate(in: store, traces: deletion)
    let defaults = try #require(UserDefaults(suiteName: suite))
    #expect(defaults.object(forKey: Pref.pendingPhotoDeletions.key) == nil)
  }

  @Test func aFailedDayDeletionCannotScheduleALatePhoto() throws {
    let store = try fixture.store()
    let entry = DayEntry(body: "", calendarDate: fixture.day, drawingData: try fixture.drawing(fixture.kept))
    store.mainContext.insert(entry)
    try store.mainContext.save()
    #expect(throws: CocoaError.self) {
      try entry.deleteAllForSameDate(in: store, traces: mirrored()) { _ in throw CocoaError(.fileWriteUnknown) }
    }
    #expect(preferences.pendingPhotos.isEmpty)
  }

  @Test func deletingADayWhileSignedOutNotesEveryMissingPhoto() throws {
    let store = try fixture.store()
    let deletion = preferences.tracedPhotos(isMirrored: { _ in true }, identity: { nil })
    let entry = DayEntry(body: "", calendarDate: fixture.day)
    let links = [fixture.kept, PhotoLink(role: .traced)]
    entry.setDoodles(try links.map { Doodle(drawingData: try fixture.drawing($0)) })
    store.mainContext.insert(entry)
    try store.mainContext.save()
    try entry.deleteAllForSameDate(in: store, traces: deletion)
    #expect(Set(preferences.pendingPhotos.keys) == Set(links.map(\.photoID)))
  }

  @Test func deletingADoodleAfterSignOutRemovesAndNotesItsPhotoImmediately() throws {
    let store = try fixture.store()
    var signedIn = true
    let deletion = preferences.tracedPhotos(isMirrored: { _ in true }, identity: { signedIn ? "A" as NSString : nil })
    let slot = try fixture.first(store)
    let id = try #require(slot.photo?.photoID)
    signedIn = false
    try slot.deleteDoodle(in: store, traces: deletion)
    #expect(try fixture.photos(store).isEmpty)
    #expect(preferences.pendingPhotos[id] != nil)
  }
}
