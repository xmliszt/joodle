import Foundation
import SwiftData
import Testing
import os
@testable import Joodle

extension PhotoSafetyTests {
  enum Expiry { case queued, saving }

  @Test(arguments: [Expiry.queued, .saving])
  func anExpiredRemovalFinishesOnlyASaveAlreadyInProgress(at expiry: Expiry) throws {
    let store = try fixture.store()
    let slot = try fixture.first(store)
    let id = try #require(slot.photo?.photoID)
    let writer = store.mainContext
    let removed = try DoodlePhoto.deleteEntries(writer.fetch(FetchDescriptor<DayEntry>()), in: writer)
    #expect(removed == [id])
    try writer.save()

    let saving = DispatchSemaphore(value: 0)
    let resume = DispatchSemaphore(value: 0)
    let observer = NotificationCenter.default.addObserver(forName: ModelContext.willSave, object: nil, queue: nil) { note in
      guard expiry == .saving, let context = note.object as? ModelContext, context.container === store else { return }
      saving.signal()
      resume.wait()
    }
    defer { NotificationCenter.default.removeObserver(observer) }
    let ends = OSAllocatedUnfairLock(initialState: 0)
    var expire: (@MainActor @Sendable () -> Void)?
    fixture.holdingDeletion {
      DoodlePhoto.deleteUnlinkedInBackground(removed, in: store, preferences: preferences) { expired in
        expire = expired
        return { ends.withLock { $0 += 1 } }
      }
      if expiry == .queued {
        expire?()
        #expect(ends.withLock { $0 } == 1)
      }
    }
    if expiry == .saving {
      defer { resume.signal() }
      try #require(saving.wait(timeout: .now() + 3) == .success)
      expire?()
      #expect(ends.withLock { $0 } == 0)
    }
    #expect(expire != nil)
    #expect(try fixture.photos(store).count == (expiry == .queued ? 1 : 0))
    #expect(ends.withLock { $0 } == 1)
    #expect(Set(preferences.pendingPhotos.keys) == [id])
  }

  @Test func expirationDoesNotBlockTheOperationThatAlreadyHasTheStore() throws {
    let time = PhotoCleanupTime()
    var expire: (@MainActor @Sendable () -> Void)?
    let ends = OSAllocatedUnfairLock(initialState: 0)
    #expect(time.begin {
      expire = $0
      return { ends.withLock { $0 += 1 } }
    })
    try time.perform {}
    #expect(ends.withLock { $0 } == 0)
    try time.perform {
      expire?()
      #expect(ends.withLock { $0 } == 0)
      #expect(throws: CancellationError.self) { try time.perform {} }
    }
    #expect(ends.withLock { $0 } == 1)
  }

  enum Grant { case refused, expiredBeforeStart, expiredBeforeSave, completed }

  @Test(arguments: [Grant.refused, .expiredBeforeStart, .expiredBeforeSave, .completed])
  func importWritesAndReturnsTimeExactlyOnceWhileAllowed(grant: Grant) async throws {
    let store = try fixture.store()
    var expire: (@MainActor @Sendable () -> Void)?
    let ends = OSAllocatedUnfairLock(initialState: 0)
    let deletion = preferences.tracedPhotos(isMirrored: { _ in true }, identity: {
      if !Thread.isMainThread && grant == .expiredBeforeSave {
        DispatchQueue.main.sync { expire?() }
      }
      return "A" as NSString
    })
    try deletion.deleteAll(in: store, now: .distantFuture)
    store.mainContext.insert(DoodlePhoto(photoID: UUID(), imageData: nil, createdAt: .now, role: "traced"))
    try store.mainContext.save()
    let task = deletion.cleanupAfterImport(in: store) { expired in
      expire = expired
      if grant == .refused { return nil }
      if grant == .expiredBeforeStart { expired() }
      return { ends.withLock { $0 += 1 } }
    }
    #expect((task == nil) == (grant == .refused || grant == .expiredBeforeStart))
    try await task?.value
    #expect(try fixture.photos(store).count == (grant == .completed ? 0 : 1))
    let defaults = try #require(UserDefaults(suiteName: suite))
    #expect(defaults.object(forKey: Pref.pendingPhotoDeletions.key) == nil)
    #expect(ends.withLock { $0 } == (grant == .refused ? 0 : 1))
    expire?()
    #expect(ends.withLock { $0 } == (grant == .refused ? 0 : 1))
  }

  @Test func failedImportsAndLocalStoresCannotStartCleanup() throws {
    let store = try fixture.store()
    let deletion = mirrored()
    try deletion.deleteAll(in: store)
    #expect(deletion.cleanupAfterImport(in: store, succeeded: false) == nil)
    let local = preferences.tracedPhotos(isMirrored: { _ in false }, identity: { "A" as NSString })
    #expect(local.cleanupAfterImport(in: store) == nil)
    preferences.pauseCloudSync()
    #expect(deletion.cleanupAfterImport(in: store) == nil)
  }

  @Test func theQueueNeverStartsDuringAnImport() throws {
    let store = try fixture.store()
    let slot = try fixture.first(store)
    let bytes = try #require(slot.data)
    let deletion = mirrored()
    deletion.trackImport(in: store, isImport: true, id: UUID())
    DoodlePhoto.deleteUnlinkedInBackground([bytes], keeping: nil, in: store, preferences: preferences) { _ in
      Issue.record("An unfinished import requested deletion time")
      return nil
    }
    #expect(preferences.pendingPhotos.count == 1)
  }

  @Test func launchSkipsMirroredStoresAndNeedsBackgroundTimeBeforeChangingTheList() throws {
    let store = try fixture.store()
    preferences.updatePendingPhotos { $0[UUID()] = PendingPhoto(noted: .distantPast) }
    #expect(mirrored().cleanupAtLaunch(in: store) == nil)
    let local = preferences.tracedPhotos(identity: { nil })
    var requested = false
    #expect(local.cleanupAtLaunch(in: store) { _ in
      requested = true
      return nil
    } == nil)
    #expect(requested)
    mirrored().trackImport(in: store, isImport: true, id: UUID())
    #expect(local.cleanupAtLaunch(in: store) == nil)
    #expect(preferences.pendingPhotos.count == 1)
  }
}
