import Foundation
import Testing
@testable import Joodle

extension PhotoSafetyTests {
  @Test func theSwitchTurnsOffAfterAnImmediateLocalDeletion() async {
    var change = PhotoRetentionChange()
    await change.deletePhotos(preferences: preferences, syncChangePending: false) { nil }
    #expect(!change.failed && !preferences.keepPhotos)
  }

  @Test func theSwitchWaitsForThePurgeAndStaysOnWhenItFails() async {
    var change = PhotoRetentionChange()
    await change.deletePhotos(preferences: preferences, syncChangePending: true) {
      Issue.record("Deletion began with a sync change pending")
      return nil
    }
    #expect(change.restartRequired && preferences.keepPhotos)
    await change.deletePhotos(preferences: preferences, syncChangePending: false) { throw CancellationError() }
    #expect(change.failed && preferences.keepPhotos)
    change.failed = false
    await change.deletePhotos(preferences: preferences, syncChangePending: false) {
      Task { throw CocoaError(.fileWriteUnknown) }
    }
    #expect(change.failed && preferences.keepPhotos)
    change.failed = false
    await change.deletePhotos(preferences: preferences, syncChangePending: false) {
      Task { @MainActor [self] in #expect(preferences.keepPhotos) }
    }
    #expect(!change.failed && !preferences.keepPhotos)
  }
}
