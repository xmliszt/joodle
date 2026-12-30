import Foundation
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
    change.request(false, preferences: preferences, hasTracingPhotos: traced)
    #expect(change.confirmDeletion == (sync || traced))
    change.confirmDeletion = false
    #expect(preferences.keepPhotos == (sync || traced))
    change.request(true, preferences: preferences, hasTracingPhotos: true)
    #expect(preferences.keepPhotos && !change.confirmDeletion)
  }

  @Test func staysEnabledAfterFailureAndTurnsOffOnlyAfterDeletion() throws {
    let name = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: name))
    defer { defaults.removePersistentDomain(forName: name) }
    let preferences = UserPreferences(defaults: defaults)
    var change = PhotoRetentionChange()
    change.delete(preferences: preferences) { throw CocoaError(.fileWriteUnknown) }
    #expect(change.failed && preferences.keepPhotos)
    change.failed = false
    var deleted = false
    change.delete(preferences: preferences) { deleted = preferences.keepPhotos }
    #expect(deleted && !preferences.keepPhotos && !change.failed)
    #expect(!UserPreferences(defaults: defaults).keepPhotos)
  }
}
