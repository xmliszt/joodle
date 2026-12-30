import Foundation
import SwiftData
import Testing
@testable import Joodle

@MainActor final class DoodlePhotoDeletionTests {
  private let suite = "DoodlePhotoTests-\(UUID())"
  private let fixture = DoodlePhotoTests()
  private typealias Slot = DayEntry.DrawingSlot

  deinit { UserDefaults.standard.removePersistentDomain(forName: suite) }

  func preferences() throws -> UserPreferences {
    let defaults = try #require(UserDefaults(suiteName: suite))
    return UserPreferences(defaults: defaults)
  }

  @Test(arguments: [true, false])
  func switchingOffDeletesOnlyTracesAndRemembersTheDateOnlyWithSync(sync: Bool) throws {
    let store = try fixture.store()
    let preferences = try preferences()
    let deletion = preferences.tracedPhotos(isMirrored: { _ in sync }, identity: { "A" as NSString })
    preferences.isCloudSyncEnabled = sync
    let context = ModelContext(store)
    #expect(try deletion.needsConfirmation(in: context) == sync)
    let finished = try fixture.first(store)
    let traced = try fixture.first(store, photo: PhotoLink(role: .traced))
    for role in ["traced", "future"] {
      context.insert(DoodlePhoto(photoID: UUID(), imageData: nil, createdAt: .distantFuture, role: role))
    }
    try context.save()
    #expect(try deletion.needsConfirmation(in: context))
    try fixture.holdingDeletion {
      try deletion.deleteAll(in: store)
      #expect(try fixture.storedPhotoCount(store) == 2)
    }
    #expect(try fixture.photos(store).compactMap(\.role).sorted() == ["future", "kept"])
    let reader = ModelContext(store)
    #expect(try DoodlePhoto.resolve(#require(finished.data), in: reader) != nil)
    #expect(try DoodlePhoto.resolve(#require(traced.data), in: reader, editing: true) == nil)
    #expect(try DayEntry.records(on: fixture.day, in: reader).count == 2)
    reader.insert(DoodlePhoto(photoID: UUID(), imageData: nil, createdAt: .distantPast, role: "traced"))
    try reader.save()
    preferences.isCloudSyncEnabled = true
    try preferences.tracedPhotos(isMirrored: { _ in true }, identity: { "A" as NSString }).deleteLateArrivals(in: store)
    #expect(try fixture.photos(store).count == (sync ? 2 : 3))
  }

  @Test func aLocalAnswerCannotDeleteFromAStoreThatStillSyncs() throws {
    let store = try fixture.store()
    let preferences = try preferences()
    let deletion = preferences.tracedPhotos(isMirrored: { _ in true }, identity: { "A" as NSString })
    #expect(try deletion.needsConfirmation(in: ModelContext(store)))
    _ = try fixture.first(store, photo: PhotoLink(role: .traced))
    preferences.turnOffCloudSync()
    #expect(throws: CocoaError.self) { try deletion.deleteAll(in: store) }
    #expect(try fixture.photos(store).count == 1)
    preferences.isCloudSyncEnabled = true
    let date = Date(timeIntervalSince1970: 2000)
    let pending = preferences.tracedPhotos(identity: { "A" as NSString })
    #expect(throws: CocoaError.self) { try pending.deleteAll(in: store, now: date) }
    #expect(try fixture.photos(store).count == 1)
    try preferences.tracedPhotos(identity: { nil }).deleteAll(in: store, now: date)
    #expect(try fixture.photos(store).isEmpty)
    #expect(try pending.needsConfirmation(in: ModelContext(store)))
    #expect(deletion.creationDate(now: date) == date)
  }

  @Test func signingInBeforeRestartCannotBypassTheConfirmationOrLoseTheCutoff() throws {
    let store = try fixture.store()
    let preferences = try preferences()
    var identity: NSString?
    let deletion = preferences.tracedPhotos(isMirrored: { _ in false }, identity: { identity })
    #expect(try !deletion.needsConfirmation(in: ModelContext(store)))
    identity = "A"
    #expect(try deletion.needsConfirmation(in: ModelContext(store)))
    #expect(throws: CocoaError.self) { try deletion.deleteAll(in: store) }
    #expect(preferences.tracedPhotoDeletionDates.isEmpty)
  }

  enum ChangeDuringImport { case none, pause, restart, account }

  @Test(arguments: [ChangeDuringImport.none, .pause, .restart, .account])
  func anImportCleansUpOffTheMainThreadOnlyWhileTheAnswerApplies(change: ChangeDuringImport) async throws {
    let store = try fixture.store()
    let preferences = try preferences()
    let deletion = preferences.tracedPhotos(isMirrored: { _ in true }, identity: {
      if !Thread.isMainThread {
        switch change {
        case .none: break
        case .account: return "B" as NSString
        case .pause: DispatchQueue.main.sync { preferences.pauseCloudSync() }
        case .restart:
          DispatchQueue.main.sync {
            preferences.turnOffCloudSync()
            preferences.isCloudSyncEnabled = true
          }
        }
      }
      return "A" as NSString
    })
    try deletion.deleteAll(in: store, now: .distantFuture)
    let writer = ModelContext(store)
    writer.insert(DoodlePhoto(photoID: UUID(), imageData: Data([2]), createdAt: .now, role: "traced"))
    try writer.save()
    try await deletion.cleanupAfterImport(in: store)?.value
    #expect(preferences.isCloudSyncEnabled == (change != .pause))
    #expect(try fixture.photos(store).count == (change == .none ? 0 : 1))
  }

  @Test func aPreviousAnswerDoesNotApplyToAnotherAccountOrAfterRestartingSync() throws {
    let store = try fixture.store()
    let preferences = try preferences()
    let date = Date(timeIntervalSince1970: 1200)
    var account = "A"
    let a = preferences.tracedPhotos(isMirrored: { _ in true }, identity: { account as NSString })
    try a.deleteAll(in: store, now: date)
    let b = preferences.tracedPhotos(isMirrored: { _ in true }, identity: { "B" as NSString })
    try b.deleteAll(in: store, now: date.addingTimeInterval(60))
    let writer = ModelContext(store)
    writer.insert(DoodlePhoto(photoID: UUID(), imageData: nil, createdAt: date, role: "traced"))
    try writer.save()
    account = "B"
    try a.deleteLateArrivals(in: store)
    #expect(throws: CocoaError.self) { try a.deleteAll(in: store) }
    account = "A"
    #expect(try fixture.photos(store).count == 1)
    preferences.turnOffCloudSync()
    preferences.isCloudSyncEnabled = true
    try preferences.tracedPhotos(isMirrored: { _ in true }, identity: { "A" as NSString }).deleteLateArrivals(in: store)
    #expect(try fixture.photos(store).count == 1)
  }

  @Test func aPauseKeepsTheAnswerAndLateCleanupRequiresAKnownDateAndRole() throws {
    let store = try fixture.store()
    let preferences = try preferences()
    let deletion = preferences.tracedPhotos(isMirrored: { _ in true }, identity: { "A" as NSString })
    let answer = Date.distantFuture
    try deletion.deleteAll(in: store, now: answer)
    preferences.pauseCloudSync()
    let newDate = deletion.creationDate(now: Date(timeIntervalSince1970: 1000))
    #expect(newDate > answer)
    let writer = ModelContext(store)
    let rows: [(String, Date?)] = [("kept", .distantPast), ("traced", .distantPast), ("traced", nil)]
    for (role, date) in rows {
      writer.insert(DoodlePhoto(photoID: UUID(), imageData: nil, createdAt: date, role: role))
    }
    try writer.save()
    try deletion.deleteLateArrivals(in: store)
    #expect(try fixture.photos(store).count == 3)
    preferences.resumeCloudSync(sharedValue: true)
    try preferences.tracedPhotos(identity: { "A" as NSString }).deleteLateArrivals(in: store)
    #expect(try fixture.photos(store).count == 3)
    try deletion.deleteLateArrivals(in: store)
    #expect(try fixture.photos(store).compactMap(\.role).sorted() == ["kept", "traced"])
    #expect(try fixture.photos(store).first { $0.role == "traced" }?.createdAt == nil)
  }

  @Test func aClockSetBackCannotMoveTheCutoffBackOrEraseANewTrace() throws {
    let store = try fixture.store()
    let deletion = try preferences().tracedPhotos(isMirrored: { _ in true }, identity: { "A" as NSString })
    let date = Date.now.addingTimeInterval(3600)
    try deletion.deleteAll(in: store, now: date)
    try deletion.deleteAll(in: store)
    let writer = ModelContext(store)
    writer.insert(DoodlePhoto(photoID: UUID(), imageData: nil, createdAt: date, role: "traced"))
    try writer.save()
    let slot = Slot(date: fixture.day, entry: nil, index: 0)
    let new = try slot.save(paths: [fixture.line], photo: PhotoLink(role: .traced),
                            newImage: DoodlePhotoJPEG(square: fixture.square(8)), in: store, traces: deletion)
    try deletion.deleteLateArrivals(in: store)
    #expect(try fixture.photos(store).map(\.photoID) == [new?.photo?.photoID.uuidString])
  }

  @Test func aFailedDeletionDoesNotSaveTheAnswer() throws {
    let store = try fixture.store()
    _ = try fixture.first(store, photo: PhotoLink(role: .traced))
    let deletion = try preferences().tracedPhotos(isMirrored: { _ in true }, identity: { "A" as NSString })
    #expect(throws: CocoaError.self) {
      try deletion.deleteAll(in: store, now: .distantFuture) { _ in throw CocoaError(.fileWriteUnknown) }
    }
    try deletion.deleteLateArrivals(in: store)
    #expect(try fixture.photos(store).count == 1)
  }
}
