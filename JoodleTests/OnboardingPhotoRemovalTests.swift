import Foundation
import SwiftData
import Testing
@testable import Joodle

extension PhotoSafetyTests {
  @Test func revisitingOnboardingWithTheSamePhotoDoesNotScheduleItsRemoval() throws {
    let store = try fixture.store()
    let slot = try fixture.first(store)
    var photo = try #require(slot.photo)
    photo.dx += 1
    let drawing = try fixture.drawing(photo)
    _ = try OnboardingViewModel.persistDrawing(drawing, context: store.mainContext, date: fixture.day,
      premium: true, limit: 7, revisit: true, traces: mirrored())
    #expect(try DayEntry.records(on: fixture.day, in: ModelContext(store)).first?.drawingData == drawing)
    #expect(preferences.pendingPhotos.isEmpty)
  }

  @Test func revisitingOnboardingRecordsAMissingPhotoOnlyAfterCommit() throws {
    let store = try fixture.store()
    let deletion = mirrored()
    let entry = DayEntry(body: "", calendarDate: fixture.day, drawingData: try fixture.drawing(fixture.kept))
    store.mainContext.insert(entry)
    try store.mainContext.save()
    let lines = try JSONEncoder().encode([fixture.line])
    #expect(throws: CocoaError.self) {
      try OnboardingViewModel.persistDrawing(lines, context: store.mainContext, date: fixture.day,
        premium: true, limit: 7, revisit: true, traces: deletion) { _ in throw CocoaError(.fileWriteUnknown) }
    }
    #expect(preferences.pendingPhotos.isEmpty)
    _ = try OnboardingViewModel.persistDrawing(lines, context: store.mainContext, date: fixture.day,
      premium: true, limit: 7, revisit: true, traces: deletion)
    #expect(preferences.pendingPhotos[fixture.kept.photoID] != nil)
  }
}
