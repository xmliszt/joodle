import Foundation
import SwiftData
import Testing

@testable import Joodle

@MainActor
struct PhotoRetentionChangeTests {
  @Test(arguments: [(true, false), (false, true), (false, false)])
  func asksBeforeDeletingLocalOrSyncedTracingPhotos(sync: Bool, traced: Bool) throws {
    let name = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let preferences = UserPreferences(defaults: defaults)
    preferences.isCloudSyncEnabled = sync
    #expect(preferences.keepPhotos)
    var change = PhotoRetentionChange()
    let config = ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
    let context = ModelContext(try ModelContainer(for: DoodlePhoto.self, configurations: config))
    if traced {
      context.insert(DoodlePhoto(photoID: UUID(), imageData: Data([1]), createdAt: .now, role: "traced"))
      try context.save()
    }
    let traces = preferences.tracedPhotos(isMirrored: { _ in sync }, identity: { nil })
    change.request(false, preferences: preferences) { try traces.needsConfirmation(in: context) }
    #expect(change.confirmDeletion == (sync || traced))
    change.confirmDeletion = false
    #expect(preferences.keepPhotos == (sync || traced))
    change.request(true, preferences: preferences) { throw CocoaError(.fileReadUnknown) }
    #expect(!change.failed)
    #expect(preferences.keepPhotos && !change.confirmDeletion)
  }

  @Test func staysEnabledAfterFailureAndTurnsOffOnlyAfterDeletion() throws {
    let name = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let preferences = UserPreferences(defaults: defaults)
    var change = PhotoRetentionChange()
    change.request(false, preferences: preferences) { throw CocoaError(.fileReadUnknown) }
    #expect(change.failed && preferences.keepPhotos)
    change.failed = false
    change.delete(preferences: preferences) { throw CocoaError(.fileWriteUnknown) }
    #expect(change.failed && preferences.keepPhotos)
    change.failed = false
    var deleted = false
    change.delete(preferences: preferences) { deleted = preferences.keepPhotos }
    #expect(deleted && !preferences.keepPhotos && !change.failed)
    #expect(!UserPreferences(defaults: defaults).keepPhotos)
  }

  @Test func aPendingSyncChangeBlocksTheQuestionAndDeletionButAllowsEnabling() throws {
    let name = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let preferences = UserPreferences(defaults: defaults)
    var change = PhotoRetentionChange()
    change.request(false, preferences: preferences, syncChangePending: true) { true }
    #expect(change.restartRequired && !change.confirmDeletion && preferences.keepPhotos)
    change.restartRequired = false
    change.delete(preferences: preferences, syncChangePending: true) { throw CocoaError(.fileWriteUnknown) }
    #expect(change.restartRequired && !change.failed && preferences.keepPhotos)
    preferences.keepPhotos = false
    change.request(true, preferences: preferences, syncChangePending: true) { true }
    #expect(!change.restartRequired && !change.confirmDeletion && preferences.keepPhotos)
  }
}
