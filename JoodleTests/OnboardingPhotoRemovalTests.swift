import Foundation
import SwiftData
import Testing
@testable import Joodle

extension PhotoSafetyTests {
  @Test func revisitingOnboardingRecordsAMissingPhotoOnlyAfterCommit() throws {
    let store = try fixture.store()
    let deletion = mirrored()
    let account = try #require(deletion.account())
    let entry = DayEntry(body: "", calendarDate: fixture.day, drawingData: try fixture.drawing(fixture.kept))
    store.mainContext.insert(entry)
    try store.mainContext.save()
    let lines = try JSONEncoder().encode([fixture.line])
    #expect(throws: CocoaError.self) {
      try OnboardingViewModel.persistDrawing(lines, context: store.mainContext, date: fixture.day,
        premium: true, limit: 7, revisit: true, traces: deletion) { _ in throw CocoaError(.fileWriteUnknown) }
    }
    #expect(preferences[pendingPhotos: account].removed.isEmpty)
    _ = try OnboardingViewModel.persistDrawing(lines, context: store.mainContext, date: fixture.day,
      premium: true, limit: 7, revisit: true, traces: deletion)
    #expect(preferences[pendingPhotos: account].removed[fixture.kept.photoID] != nil)
  }
}
