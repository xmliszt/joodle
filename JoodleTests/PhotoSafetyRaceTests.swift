import Foundation
import SwiftData
import Testing
@testable import Joodle

extension PhotoSafetyTests {
  @Test func anImportCanStartBeforeThePhotoSaveReturns() async throws {
    let store = try fixture.store()
    let imports = preferences.photoImports
    let id = fixture.kept.photoID
    try insert(id, in: store)
    preferences.updatePendingPhotos { $0[id] = PendingPhoto(noted: .distantPast, firstLook: .distantPast) }
    let observer = NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: nil, queue: nil) { note in
      guard let context = note.object as? ModelContext, context.container === store else { return }
      let started = DispatchSemaphore(value: 0)
      DispatchQueue.global().async {
        imports.begin(UUID())
        started.signal()
      }
      #expect(started.wait(timeout: .now() + 2) == .success)
    }
    defer { NotificationCenter.default.removeObserver(observer) }
    try await mirrored().cleanupAfterImport(in: store)?.value
    #expect(imports.current == nil)
    #expect(try fixture.photos(store).isEmpty)
  }

  @Test func resettingPreferencesCancelsAQueuedPhotoDeletion() throws {
    let store = try fixture.store()
    let slot = try fixture.first(store)
    try fixture.holdingDeletion {
      try slot.deleteDoodle(in: store, traces: mirrored())
      preferences.resetToDefaults()
    }
    #expect(try fixture.photos(store).count == 1)
    #expect(preferences.pendingPhotos.isEmpty)
  }

  @Test func anotherReplacementStartsBothWaitsAgain() async throws {
    let store = try fixture.store()
    let slot = try fixture.first(store)
    let id = try #require(slot.photo?.photoID)
    preferences.updatePendingPhotos { $0[id] = PendingPhoto(noted: .distantPast, firstLook: .distantPast) }
    let before = Date.now
    _ = try slot.save(paths: [fixture.line], photo: fixture.kept, newImage: DoodlePhotoJPEG(square: fixture.square(8)),
                      in: store, traces: mirrored())
    let note = try #require(preferences.pendingPhotos[id])
    #expect(note.noted >= before)
    try await mirrored().cleanupAfterImport(in: store, now: note.noted.addingTimeInterval(30 * 86_400))?.value
    #expect(try fixture.photos(store).count == 2)
  }

  private final class ScanDefaults: UserDefaults {
    var beforeRead: (() -> Void)?

    override func object(forKey key: String) -> Any? {
      if Thread.isMainThread, key == Pref.pendingPhotoDeletions.key, let action = beforeRead {
        beforeRead = nil
        action()
      }
      return super.object(forKey: key)
    }
  }

  @Test func aPhotoImportedWhileRecordingARemovalWaitsForItsDay() throws {
    let store = try fixture.store()
    let slot = try fixture.first(store)
    let id = try #require(slot.photo?.photoID)
    try store.mainContext.delete(model: DoodlePhoto.self)
    try store.mainContext.save()
    let defaults = try #require(ScanDefaults(suiteName: suite))
    let user = UserPreferences(defaults: defaults)
    let deletion = user.tracedPhotos(isMirrored: { _ in true }, identity: { nil })
    defaults.beforeRead = { [self] in
      let event = UUID()
      user.photoImports.begin(event)
      do { try insert(id, in: store) } catch { Issue.record(error) }
      #expect(user.photoImports.finish(event, succeeded: true))
    }
    try slot.deleteDoodle(in: store, traces: deletion)
    #expect(defaults.beforeRead == nil)
    #expect(try fixture.photos(store).count == 1)
    #expect(user.pendingPhotos[id] != nil)
  }

  @Test(arguments: [true, false])
  func aSaveInTheScannedJournalProtectsAPhotoLinkedAfterTheFetch(sameStore: Bool) async throws {
    let store = try fixture.store()
    let target = try sameStore ? store : fixture.store()
    let id = fixture.kept.photoID
    let bytes = try fixture.drawing(fixture.kept)
    let day = fixture.day
    try insert(id, in: store)
    let lines = try JSONEncoder().encode([fixture.line])
    store.mainContext.insert(DayEntry(body: "", calendarDate: "2025-01-01", drawingData: lines))
    try store.mainContext.save()
    preferences.updatePendingPhotos { $0[id] = PendingPhoto(noted: .distantPast, firstLook: .distantPast) }
    let pending = preferences.pendingPhotos
    let revision = try #require(preferences.photoImports.current)
    try await mirrored().checkPending(pending, due: pending, now: .now, revision: revision,
                                      in: store, time: PhotoCleanupTime()) { drawing in
      let writer = ModelContext(target)
      writer.insert(DayEntry(body: "", calendarDate: day, drawingData: bytes))
      try writer.save()
      return try DoodlePhoto.Reference.read(drawing)
    }
    #expect(try DayEntry.records(on: day, in: ModelContext(target)).first?.drawingData == bytes)
    #expect(try fixture.photos(store).count == (sameStore ? 1 : 0))
    #expect((preferences.pendingPhotos[id] != nil) == sameStore)
  }

  enum AfterScan: CaseIterable { case pause, edit, expire, nextImport, failedImport, beginImport }

  @Test(arguments: AfterScan.allCases)
  func aChangeAfterTheBackgroundScanCannotDiscardPhotosOrNewRequests(change: AfterScan) async throws {
    let store = try fixture.store()
    let id = fixture.kept.photoID
    let next = UUID()
    let defaults = try #require(ScanDefaults(suiteName: suite))
    let user = UserPreferences(defaults: defaults)
    let deletion = user.tracedPhotos(isMirrored: { _ in true }, identity: { nil })
    user.updatePendingPhotos { $0[id] = PendingPhoto(noted: .distantPast, firstLook: .distantPast) }
    try insert(id, in: store)
    let task = deletion.cleanupAfterImport(in: store) { expiration in
      defaults.beforeRead = {
        switch change {
        case .pause: user.pauseCloudSync()
        case .beginImport: deletion.trackImport(in: store, isImport: true, id: UUID())
        case .failedImport: deletion.cleanupAfterImport(in: store, succeeded: false)
        case .nextImport: deletion.cleanupAfterImport(in: store, backgroundTime: { _ in nil })
        case .edit: user.rememberRemoval([next])
        case .expire: expiration()
        }
      }
      return {}
    }
    try await task?.value
    #expect(defaults.beforeRead == nil)
    #expect(try fixture.photos(store).count == 1)
    let pending = user.pendingPhotos
    #expect(pending[id] != nil)
    #expect((pending[next] != nil) == (change == .edit))
  }

  @Test func missingIDsExpireWithoutTryingToReadDays() async throws {
    let store = try fixture.store()
    let deletion = mirrored()
    preferences.updatePendingPhotos { $0[UUID()] = PendingPhoto(noted: .distantPast) }
    let time = PhotoCleanupTime()
    time.finish()
    #expect(try DoodlePhoto.deleteUnlinked([:], in: store.mainContext, time: time))
    try await deletion.cleanupAfterImport(in: store)?.value
    #expect(preferences.pendingPhotos.isEmpty)
  }

  @Test func anEditDuringThePhotoCommitKeepsItsNewRequest() async throws {
    let store = try fixture.store()
    let deletion = mirrored()
    let id = UUID()
    let next = UUID()
    try insert(id, in: store)
    preferences.updatePendingPhotos { $0[id] = PendingPhoto(noted: .distantPast, firstLook: .distantPast) }
    let observer = NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: nil, queue: nil) { [self] note in
      guard let context = note.object as? ModelContext, context.container === store else { return }
      #expect(throws: CocoaError.self) { try DoodlePhoto.reservePhotos(in: store) }
      DispatchQueue.main.sync { preferences.rememberRemoval([next, id]) }
    }
    defer { NotificationCenter.default.removeObserver(observer) }
    try await deletion.cleanupAfterImport(in: store)?.value
    #expect(try fixture.photos(store).isEmpty)
    #expect(Set(preferences.pendingPhotos.keys) == [id, next])
  }

  @Test func anUnreadableReplacementCannotAuthorizeDeletion() throws {
    let store = try fixture.store()
    let slot = try fixture.first(store)
    let drawing = try #require(slot.data)
    try store.mainContext.delete(model: DayEntry.self)
    try store.mainContext.save()
    DoodlePhoto.deleteUnlinkedInBackground([drawing], keeping: Data([1]), in: store, preferences: preferences)
    #expect(try fixture.photos(store).count == 1)
    #expect(preferences.pendingPhotos.isEmpty)
  }
}
