import Foundation
import SwiftData
import Testing
import os
@testable import Joodle

extension PhotoSafetyTests {
  @Test func aRefusedOrFailedExplicitPurgeCannotSaveTheAnswerOrPartOfTheDeletion() async throws {
    let store = try fixture.store()
    let deletion = mirrored()
    let account = try #require(deletion.account())
    let waiting = UUID()
    let snapshot = PendingPhotos(replaced: [waiting: .now])
    preferences[pendingPhotos: account] = snapshot
    try insert(waiting, in: store)
    try insert(UUID(), role: "traced", in: store)
    #expect(deletion.cleanupAfterImport(in: store) == nil)
    #expect(throws: CancellationError.self) {
      try deletion.deleteAll(in: store, backgroundTime: { _ in nil })
    }
    await #expect(throws: CocoaError.self) {
      try await deletion.deleteAll(in: store, commit: { _ in throw CocoaError(.fileWriteUnknown) })?.value
    }
    #expect(try fixture.photos(store).count == 2)
    #expect(preferences[pendingPhotos: account] == snapshot)
    #expect(preferences.tracedPhotoDeletionDates.isEmpty)
    try await deletion.deleteAll(in: store)?.value
    #expect(try fixture.photos(store).isEmpty)
    #expect(preferences.tracedPhotoDeletionDates[account] != nil)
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

  @Test func aRestoreBlocksTheDeletionUntilTheNextImport() async throws {
    let store = try fixture.store()
    let deletion = mirrored()
    let account = try #require(deletion.account())
    let id = UUID()
    preferences[pendingPhotos: account].removed[id] = .now
    try insert(id, in: store)
    try DoodlePhoto.reservePhotos(in: store)
    await #expect(throws: CocoaError.self) { try await deletion.cleanupAfterImport(in: store)?.value }
    DoodlePhoto.releasePhotos(in: store)
    #expect(try fixture.photos(store).count == 1)
    try await deletion.cleanupAfterImport(in: store)?.value
    #expect(try fixture.photos(store).isEmpty)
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
}
