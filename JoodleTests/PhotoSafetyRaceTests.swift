import Foundation
import SwiftData
import Testing
import os
@testable import Joodle

extension PhotoSafetyTests {
  enum DuringScan: CaseIterable { case pause, switchAccount, restore, edit, expire, unrelatedSave, nextImport }

  @Test(arguments: DuringScan.allCases)
  func aChangeDuringTheBackgroundScanCannotDiscardPhotosOrNewRequests(change: DuringScan) async throws {
    let store = try fixture.store()
    let other = try fixture.store()
    let checked = OSAllocatedUnfairLock(initialState: false)
    let id = fixture.kept.photoID
    let next = UUID()
    let account = try #require(mirrored().account())
    let bytes = try fixture.drawing(fixture.kept)
    var expire: (@MainActor @Sendable () -> Void)?
    let deletion = preferences.tracedPhotos(isMirrored: { _ in true }, identity: { [self] in
      if !Thread.isMainThread {
        checked.withLock { $0 = true }
        if change == .switchAccount { return "B" as NSString }
        DispatchQueue.main.sync {
          switch change {
          case .pause: preferences.pauseCloudSync()
          case .nextImport: mirrored().cleanupAfterImport(in: store, backgroundTime: { _ in nil })
          case .restore, .unrelatedSave:
            let context = (change == .restore ? store : other).mainContext
            context.insert(DayEntry(body: "", calendarDate: fixture.day, drawingData: bytes))
            do { try context.save() } catch { Issue.record(error) }
          case .edit: preferences[pendingPhotos: account].removed[next] = .now
          case .expire: expire?()
          case .switchAccount: break
          }
        }
      }
      return "A" as NSString
    })
    preferences[pendingPhotos: account].removed[id] = .now
    try insert(id, in: store)
    let task = deletion.cleanupAfterImport(in: store) { expiration in
      expire = expiration
      return {}
    }
    try await task?.value
    #expect(checked.withLock { $0 })
    let deleted = change == .unrelatedSave
    #expect(try fixture.photos(store).count == (deleted ? 0 : 1))
    let pending = preferences[pendingPhotos: account].removed
    #expect((pending[id] == nil) == deleted)
    #expect((pending[next] != nil) == (change == .edit))
  }

  @Test func missingIDsExpireWithoutTryingToReadDays() async throws {
    let store = try fixture.store()
    let deletion = mirrored()
    let account = try #require(deletion.account())
    preferences[pendingPhotos: account].removed[UUID()] = .distantPast
    store.mainContext.insert(DayEntry(body: "", calendarDate: fixture.day, drawingData: Data([1])))
    try store.mainContext.save()
    try await deletion.cleanupAfterImport(in: store)?.value
    #expect(preferences[pendingPhotos: account].removed.isEmpty)
  }

  @Test func anEditDuringThePhotoCommitKeepsItsNewRequest() async throws {
    let store = try fixture.store()
    let deletion = mirrored()
    let account = try #require(deletion.account())
    let id = UUID()
    let next = UUID()
    try insert(id, in: store)
    preferences[pendingPhotos: account].removed[id] = .now
    let observer = NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: nil, queue: nil) { [self] note in
      guard let context = note.object as? ModelContext, context.container === store else { return }
      #expect(throws: CocoaError.self) { try DoodlePhoto.reservePhotos(in: store) }
      DispatchQueue.main.sync { preferences[pendingPhotos: account].removed[next] = .now }
    }
    defer { NotificationCenter.default.removeObserver(observer) }
    try await deletion.cleanupAfterImport(in: store)?.value
    #expect(try fixture.photos(store).isEmpty)
    #expect(preferences[pendingPhotos: account].removed[next] != nil)
  }

  @Test func anUnknownAccountNeverStartsCleanupOrAdoptsARequest() throws {
    let store = try fixture.store()
    let defaults = try #require(UserDefaults(suiteName: suite))
    let deletion = preferences.tracedPhotos(isMirrored: { _ in true }, identity: { nil })
    deletion.rememberMissing([UUID()], in: store)
    let slot = try fixture.first(store)
    _ = try slot.save(paths: [fixture.line], photo: fixture.kept,
                      newImage: DoodlePhotoJPEG(square: fixture.square(8)), in: store, traces: deletion)
    #expect(deletion.cleanupAfterImport(in: store) == nil)
    #expect(preferences.completedPhotoImport == nil)
    #expect(defaults.object(forKey: Pref.pendingPhotoDeletions.key) == nil)
  }

  @Test func anUnreadableReplacementCannotAuthorizeDeletion() throws {
    let store = try fixture.store()
    let slot = try fixture.first(store)
    let drawing = try #require(slot.data)
    try store.mainContext.delete(model: DayEntry.self)
    try store.mainContext.save()
    DoodlePhoto.deleteUnlinkedInBackground(drawing, keeping: Data([1]), in: store, traces: mirrored())
    #expect(try fixture.photos(store).count == 1)
  }
}
