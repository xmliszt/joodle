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

  enum Removal: CaseIterable { case day, doodle, photo }

  @Test func aMissingPhotoNeedsOnlyANoteWhileWaitingForTheRow() throws {
    let store = try fixture.store()
    let deletion = mirrored()
    let account = try #require(deletion.account())
    let drawing = try fixture.drawing(fixture.kept)
    let afterSave = DoodlePhoto.deletionAfterSave(drawing, keeping: nil, in: store.mainContext, traces: deletion) { _ in
      Issue.record("A missing photo requested background time")
      return nil
    }
    afterSave()
    #expect(preferences[pendingPhotos: account][fixture.kept.photoID] != nil)
  }

  @Test(arguments: [true, false], [true, false])
  func aRestoredCopySurvivesTheOriginalDeletion(originalPresent: Bool, duringCommit: Bool) async throws {
    let store = try fixture.store()
    let slot = try fixture.first(store)
    let deletion = mirrored()
    let id = try #require(slot.photo?.photoID)
    if !originalPresent {
      try store.mainContext.delete(model: DoodlePhoto.self)
      try store.mainContext.save()
    }
    func deliverCopy() throws {
      let writer = ModelContext(store)
      writer.insert(DoodlePhoto(photoID: id, imageData: nil, createdAt: .now, role: "kept"))
      try writer.save()
    }
    try fixture.holdingDeletion {
      _ = try slot.save(paths: [], photo: nil, in: store, traces: deletion, commit: { writer in
        try writer.save()
        if duringCommit { try deliverCopy() }
      })
      if !duringCommit { try deliverCopy() }
    }
    let copies = try fixture.photos(store)
    #expect(copies.count == 1)
    #expect(copies.first?.imageData == nil)
    try await deletion.cleanupAfterImport(in: store, now: Date.now.addingTimeInterval(31 * 86_400))?.value
    #expect(try fixture.photos(store).isEmpty)
  }

  @Test(arguments: Removal.allCases, [true, false])
  func explicitRemovalDeletesNowAndAlsoCatchesALateCopy(action: Removal, arrived: Bool) async throws {
    let store = try fixture.store()
    let deletion = mirrored()
    let account = try #require(deletion.account())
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
    #expect(Set(preferences[pendingPhotos: account].keys) == [id])
    try insert(id, in: store)
    try await deletion.cleanupAfterImport(in: store)?.value
    #expect(try fixture.photos(store).count == 1)
    try await deletion.cleanupAfterImport(in: store, now: Date.now.addingTimeInterval(31 * 86_400))?.value
    #expect(try fixture.photos(store).isEmpty)
    #expect(preferences[pendingPhotos: account].isEmpty)
    let entries = try ModelContext(store).fetch(FetchDescriptor<DayEntry>())
    #expect(entries.count == (action == .photo ? 1 : 0))
  }

  @Test func anAccountChangeDuringTheSaveLeavesThePhotoAlone() throws {
    let store = try fixture.store()
    var user = "A"
    let deletion = preferences.tracedPhotos(isMirrored: { _ in true }, identity: { user as NSString })
    let account = try #require(deletion.account())
    let slot = try fixture.first(store)
    _ = try slot.save(paths: [], photo: nil, in: store, traces: deletion, commit: { writer in
      try writer.save()
      user = "B"
    })
    #expect(try fixture.photos(store).count == 1)
    #expect(preferences[pendingPhotos: account].isEmpty)
  }

  @Test func aFailedDayDeletionCannotScheduleALatePhoto() throws {
    let store = try fixture.store()
    let entry = DayEntry(body: "", calendarDate: fixture.day, drawingData: try fixture.drawing(fixture.kept))
    store.mainContext.insert(entry)
    try store.mainContext.save()
    let account = try #require(mirrored().account())
    #expect(throws: CocoaError.self) {
      try entry.deleteAllForSameDate(in: store, traces: mirrored()) { _ in throw CocoaError(.fileWriteUnknown) }
    }
    #expect(preferences[pendingPhotos: account].isEmpty)
  }

  @Test func aDayWithMultipleMissingPhotosSchedulesEachOnlyForTheMirroredAccount() throws {
    let store = try fixture.store()
    let deletion = mirrored()
    let account = try #require(deletion.account())
    let local = preferences.tracedPhotos(isMirrored: { _ in false }, identity: { "A" as NSString })
    var user = "A"
    let switched = preferences.tracedPhotos(isMirrored: { _ in true }, identity: { user as NSString })
    user = "B"
    for current in [local, switched, deletion] {
      let entry = DayEntry(body: "", calendarDate: fixture.day)
      let links = [fixture.kept, PhotoLink(role: .traced)]
      entry.setDoodles(try links.map { Doodle(drawingData: try fixture.drawing($0)) })
      store.mainContext.insert(entry)
      try store.mainContext.save()
      try entry.deleteAllForSameDate(in: store, traces: current)
      let expected = current.isMirrored(store) && current.account() != nil ? Set(links.map(\.photoID)) : []
      #expect(Set(preferences[pendingPhotos: account].keys) == expected)
    }
  }
}
