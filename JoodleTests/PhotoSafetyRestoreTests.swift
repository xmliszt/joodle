import Foundation
import SwiftData
import Testing
@testable import Joodle

extension PhotoSafetyTests {
  func backup(of store: ModelContainer, in directory: URL) throws -> URL {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let entries = try store.mainContext.fetch(FetchDescriptor<DayEntry>())
    return try #require(try BackupManager.shared.writeBackup(entries, moods: [], to: directory)).url
  }

  func restoreStore() throws -> ModelContainer {
    let configuration = ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
    return try ModelContainer(for: DayEntry.self, DayMood.self, DoodlePhoto.self, configurations: configuration)
  }

  @Test func aPhotoRestoredOnTheTabletCanReachThePhoneBeforeItsDay() async throws {
    let phone = try fixture.store()
    let tablet = try restoreStore()
    let deletion = mirrored()
    let slot = try fixture.first(phone)
    let id = try #require(slot.photo?.photoID)
    let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let url = try backup(of: phone, in: directory)
    try slot.deleteDoodle(in: phone, traces: deletion)
    #expect(try fixture.photos(phone).isEmpty)

    let manager = BackupManager.shared
    let plan = try manager.prepareRestore(from: url, into: tablet)
    _ = try manager.restoreBackup(plan, into: tablet)
    let day = try #require(try DayEntry.records(on: fixture.day, in: ModelContext(tablet)).first)
    let bytes = try #require(day.drawingData)
    let photo = try #require(try DoodlePhoto.resolve(bytes, in: ModelContext(tablet)))
    #expect(photo.link.photoID == id)

    phone.mainContext.insert(DoodlePhoto(photoID: id, imageData: photo.imageData, createdAt: .now, role: "kept"))
    try phone.mainContext.save()
    let now = Date.now
    try await deletion.cleanupAfterImport(in: phone, now: now.addingTimeInterval(86_400))?.value
    #expect(try fixture.photos(phone).count == 1)
    phone.mainContext.insert(DayEntry(body: "", calendarDate: fixture.day, drawingData: bytes))
    try phone.mainContext.save()
    try await deletion.cleanupAfterImport(in: phone, now: now.addingTimeInterval(2 * 86_400))?.value
    try await deletion.cleanupAfterImport(in: phone, now: now.addingTimeInterval(31 * 86_400))?.value
    #expect(try DoodlePhoto.resolve(bytes, in: ModelContext(phone))?.imageData == photo.imageData)
  }

  @Test(arguments: [true, false])
  func aReplacementWaitsThirtyDaysAndOnlyAnUnlinkedPhotoGoes(linked: Bool) async throws {
    let store = try fixture.store()
    let deletion = mirrored()
    let slot = try fixture.first(store)
    let bytes = try #require(slot.data)
    _ = try slot.save(paths: [fixture.line], photo: fixture.kept, newImage: DoodlePhotoJPEG(square: fixture.square(8)),
                      in: store, traces: deletion)
    if linked {
      store.mainContext.insert(DayEntry(body: "", calendarDate: "2026-12-23", drawingData: bytes))
      try store.mainContext.save()
    }
    let now = Date.now
    try await deletion.cleanupAfterImport(in: store, now: now.addingTimeInterval(29 * 86_400))?.value
    #expect(try DoodlePhoto.resolve(bytes, in: ModelContext(store)) != nil)
    try await deletion.cleanupAfterImport(in: store, now: now.addingTimeInterval(31 * 86_400))?.value
    #expect(try (DoodlePhoto.resolve(bytes, in: ModelContext(store)) != nil) == linked)
    #expect(try fixture.photos(store).count == (linked ? 2 : 1))
  }
}
