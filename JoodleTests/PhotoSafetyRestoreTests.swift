import Foundation
import SwiftData
import Testing
@testable import Joodle

extension PhotoSafetyTests {
  private func backup(of store: ModelContainer, in directory: URL) throws -> URL {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let entries = try store.mainContext.fetch(FetchDescriptor<DayEntry>())
    return try #require(try BackupManager.shared.writeBackup(entries, moods: [], to: directory)).url
  }

  private func restoreStore() throws -> ModelContainer {
    let configuration = ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
    return try ModelContainer(for: DayEntry.self, DayMood.self, DoodlePhoto.self, configurations: configuration)
  }

  @Test func anotherWindowCannotDeleteTheJPEGAboutToBeRestored() throws {
    let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    let config = ModelConfiguration(url: directory.appendingPathComponent("demo.store"), cloudKitDatabase: .none)
    let store = try ModelContainer(for: DayEntry.self, DayMood.self, DoodlePhoto.self, configurations: config)
    let slot = try fixture.first(store)
    let bytes = try #require(slot.data)
    let manager = BackupManager.shared
    let plan = try manager.prepareRestore(from: backup(of: store, in: directory), into: store)
    var held = false
    defer { if held { DoodlePhoto.deletionQueue.resume() } }
    _ = try manager.restoreBackup(plan, into: store, preferences: preferences, freeSpace: { _ in
      if !held {
        DoodlePhoto.deletionQueue.suspend()
        held = true
        try slot.deleteDoodle(in: store, traces: mirrored())
      }
      return Int.max
    }, commit: { writer in
      try #require(held)
      DoodlePhoto.deletionQueue.resume()
      held = false
      DoodlePhoto.finishDeletions()
      try writer.save()
    })
    let reader = ModelContext(store)
    #expect(try DayEntry.records(on: fixture.day, in: reader).first?.drawingData == bytes)
    #expect(try DoodlePhoto.resolve(bytes, in: reader) != nil)
  }

  @Test func restoreNotesAMissingPhotoOnlyAfterReplacingItsDay() async throws {
    let store = try restoreStore()
    let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    store.mainContext.insert(DayEntry(body: "old", calendarDate: "2025-01-01"))
    try store.mainContext.save()
    let url = try backup(of: store, in: directory)
    store.mainContext.insert(DayEntry(body: "", calendarDate: fixture.day, drawingData: try fixture.drawing(fixture.kept)))
    try store.mainContext.save()
    let manager = BackupManager.shared
    let plan = try manager.prepareRestore(from: url, into: store)
    #expect(throws: CocoaError.self) {
      try manager.restoreBackup(plan, into: store, preferences: preferences, commit: { _ in throw CocoaError(.fileWriteUnknown) })
    }
    #expect(preferences.pendingPhotos.isEmpty)
    _ = try manager.restoreBackup(plan, into: store, preferences: preferences)
    DoodlePhoto.finishDeletions()
    try insert(fixture.kept.photoID, in: store)
    let later = Date.now.addingTimeInterval(30 * 86_400)
    try await mirrored().cleanupAfterImport(in: store, now: later)?.value
    try await mirrored().cleanupAfterImport(in: store, now: later.addingTimeInterval(86_400))?.value
    #expect(try fixture.photos(store).isEmpty)
  }

  @Test(arguments: [true, false])
  func restoreSavesBeforeRemovingPhotosAndDefersRemovalDuringImport(importing: Bool) throws {
    let store = try restoreStore()
    let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    store.mainContext.insert(DayEntry(body: "restored", calendarDate: "2025-01-01"))
    try store.mainContext.save()
    let url = try backup(of: store, in: directory)
    let slot = try fixture.first(store)
    let id = try #require(slot.photo?.photoID)
    let manager = BackupManager.shared
    let plan = try manager.prepareRestore(from: url, into: store)
    if importing { preferences.photoImports.begin(UUID()) }
    _ = try manager.restoreBackup(plan, into: store, preferences: preferences, commit: { writer in
      try writer.save()
      #expect(try fixture.storedPhotoCount(store) == 1)
      #expect(preferences.pendingPhotos.isEmpty)
    })
    #expect(try ModelContext(store).fetch(FetchDescriptor<DayEntry>()).map(\.body) == ["restored"])
    #expect(Set(preferences.pendingPhotos.keys) == [id])
    #expect(try fixture.photos(store).count == (importing ? 1 : 0))
  }

  @Test func cleanupCannotRemoveTheJPEGARestoreIsAboutToReuse() async throws {
    let store = try restoreStore()
    let deletion = mirrored()
    let slot = try fixture.first(store)
    let bytes = try #require(slot.data)
    let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let url = try backup(of: store, in: directory)
    _ = try slot.save(paths: [fixture.line], photo: fixture.kept, newImage: DoodlePhotoJPEG(square: fixture.square(8)),
                      in: store, traces: deletion)
    let manager = BackupManager.shared
    let plan = try manager.prepareRestore(from: url, into: store)
    let first = Date.now.addingTimeInterval(30 * 86_400)
    try await deletion.cleanupAfterImport(in: store, now: first)?.value
    let (ready, signal) = AsyncStream.makeStream(of: Void.self)
    let resume = DispatchSemaphore(value: 0)
    let restoring = UserPreferences(defaults: try #require(UserDefaults(suiteName: suite)))
    let restore = Task.detached {
      defer { signal.finish() }
      return try manager.restoreBackup(plan, into: store, preferences: restoring, commit: { writer in
        signal.yield()
        resume.wait()
        try writer.save()
      })
    }
    let later = first.addingTimeInterval(86_400)
    do {
      defer { resume.signal() }
      var iterator = ready.makeAsyncIterator()
      let reachedSave: Void? = await iterator.next()
      try #require(reachedSave != nil)
      await #expect(throws: CocoaError.self) { try await deletion.cleanupAfterImport(in: store, now: later)?.value }
    }
    _ = try await restore.value
    #expect(try fixture.photos(store).map(\.photoID) == [slot.photo?.photoID.uuidString])
    try await deletion.cleanupAfterImport(in: store, now: later)?.value
    #expect(try DoodlePhoto.resolve(bytes, in: ModelContext(store)) != nil)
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
    _ = try manager.restoreBackup(plan, into: tablet, preferences: preferences)
    let reader = ModelContext(tablet)
    let day = try #require(try DayEntry.records(on: fixture.day, in: reader).first)
    let bytes = try #require(day.drawingData)
    let photo = try #require(try DoodlePhoto.resolve(bytes, in: reader))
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
  func aRestoredPhotoWinsOverPlainLinesWhenTheTwoDaysMerge(photoFirst: Bool) async throws {
    let store = try fixture.store()
    let deletion = mirrored()
    let slot = try fixture.first(store)
    let bytes = try #require(slot.data)
    let id = try #require(slot.photo?.photoID)
    let jpeg = try #require(try DoodlePhoto.resolve(bytes, in: store.mainContext)?.imageData)
    _ = try slot.save(paths: [fixture.line], photo: nil, in: store, traces: deletion)
    #expect(try fixture.photos(store).isEmpty)
    let pending = preferences.pendingPhotos
    func importPhoto() throws {
      store.mainContext.insert(DoodlePhoto(photoID: id, imageData: jpeg, createdAt: .now, role: "kept"))
      try store.mainContext.save()
    }
    if photoFirst { try importPhoto() }
    let other = DayEntry(body: "", calendarDate: fixture.day, drawingData: bytes)
    other.createdAt = .distantPast
    store.mainContext.insert(other)
    try store.mainContext.save()
    let entries = try DayEntry.records(on: fixture.day, in: store.mainContext)
    try #require(DayEntry.mergeSelectedDuplicates(entries, in: store.mainContext))
    #expect(preferences.pendingPhotos == pending)
    let first = Date.now.addingTimeInterval(30 * 86_400)
    try await deletion.cleanupAfterImport(in: store, now: first)?.value
    if !photoFirst { try importPhoto() }
    try await deletion.cleanupAfterImport(in: store, now: first.addingTimeInterval(86_400))?.value
    let reader = ModelContext(store)
    let day = try #require(try DayEntry.records(on: fixture.day, in: reader).first)
    #expect(day.doodleCount == 1)
    let merged = try #require(day.drawingData)
    #expect(try DoodlePhoto.resolve(merged, in: reader)?.imageData == jpeg)
    #expect(preferences.pendingPhotos.isEmpty)
  }

  enum Return: CaseIterable { case replacement, restoredTogether, restoredPhotoFirst }

  @Test(arguments: Return.allCases, [true, false])
  func aDayArrivingAfterFortyOneDaysStillHasItsPhoto(delivery: Return, earlyImport: Bool) async throws {
    let store = try fixture.store()
    let deletion = mirrored()
    let slot = try fixture.first(store)
    let bytes = try #require(slot.data)
    let id = try #require(slot.photo?.photoID)
    let jpeg = try #require(try DoodlePhoto.resolve(bytes, in: store.mainContext)?.imageData)
    if delivery == .replacement {
      _ = try slot.save(paths: [fixture.line], photo: fixture.kept, newImage: DoodlePhotoJPEG(square: fixture.square(8)),
                        in: store, traces: deletion)
    } else {
      try slot.deleteDoodle(in: store, traces: deletion)
      #expect(try fixture.photos(store).isEmpty)
    }
    if earlyImport { try await deletion.cleanupAfterImport(in: store)?.value }
    let later = Date.now.addingTimeInterval(41 * 86_400)
    let first = UUID(), second = UUID()
    deletion.trackImport(in: store, isImport: true, id: first)
    if delivery != .replacement {
      store.mainContext.insert(DoodlePhoto(photoID: id, imageData: jpeg, createdAt: later, role: "kept"))
      try store.mainContext.save()
    }
    func importDay() throws {
      let writer = ModelContext(store)
      if let day = try DayEntry.records(on: fixture.day, in: writer).first {
        day.drawingData = bytes
      } else {
        writer.insert(DayEntry(body: "", calendarDate: fixture.day, drawingData: bytes))
      }
      try writer.save()
    }
    if delivery == .restoredTogether { try importDay() }
    try await deletion.cleanupAfterImport(in: store, id: first, now: later)?.value
    #expect(preferences.pendingPhotos[id]?.firstLook == later)
    deletion.trackImport(in: store, isImport: true, id: second)
    if delivery != .restoredTogether { try importDay() }
    try await deletion.cleanupAfterImport(in: store, id: second, now: later.addingTimeInterval(60))?.value
    #expect(try DoodlePhoto.resolve(bytes, in: ModelContext(store))?.imageData == jpeg)
    try await deletion.cleanupAfterImport(in: store, now: later.addingTimeInterval(86_400))?.value
    #expect(preferences.pendingPhotos.isEmpty)
    #expect(try DoodlePhoto.resolve(bytes, in: ModelContext(store))?.imageData == jpeg)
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
    try await deletion.cleanupAfterImport(in: store, now: now.addingTimeInterval(30 * 86_400))?.value
    #expect(try DoodlePhoto.resolve(bytes, in: ModelContext(store)) != nil)
    #expect(deletion.cleanupAfterImport(in: store, now: now.addingTimeInterval(31 * 86_400 - 1)) == nil)
    try await deletion.cleanupAfterImport(in: store, now: now.addingTimeInterval(31 * 86_400))?.value
    #expect(try (DoodlePhoto.resolve(bytes, in: ModelContext(store)) != nil) == linked)
    #expect(try fixture.photos(store).count == (linked ? 2 : 1))
  }

  @Test(arguments: [true, false])
  func anUnmirroredLaunchChecksReplacementsAcrossRestarts(syncWhenReplaced: Bool) async throws {
    let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    func open() throws -> ModelContainer {
      let config = ModelConfiguration(url: directory.appendingPathComponent("demo.store"), cloudKitDatabase: .none)
      return try ModelContainer(for: DayEntry.self, DoodlePhoto.self, configurations: config)
    }
    if !syncWhenReplaced { preferences.turnOffCloudSync() }
    let id: UUID
    do {
      let store = try open()
      let slot = try fixture.first(store)
      id = try #require(slot.photo?.photoID)
      let deletion = preferences.tracedPhotos(isMirrored: { _ in syncWhenReplaced }, identity: { nil })
      _ = try slot.save(paths: [fixture.line], photo: fixture.kept, newImage: DoodlePhotoJPEG(square: fixture.square(8)),
                        in: store, traces: deletion)
      #expect(try fixture.photos(store).count == 2)
    }
    preferences.turnOffCloudSync()
    let noted = try #require(preferences.pendingPhotos[id]?.noted)
    for hour in [29 * 24, 30 * 24, 31 * 24 - 1, 31 * 24] {
      let store = try open()
      let user = UserPreferences(defaults: try #require(UserDefaults(suiteName: suite)))
      let deletion = user.tracedPhotos(identity: { nil })
      let now = noted.addingTimeInterval(Double(hour * 3600))
      try await deletion.cleanupAtLaunch(in: store, now: now)?.value
      #expect(try fixture.photos(store).count == (hour == 31 * 24 ? 1 : 2))
      #expect(user.pendingPhotos.isEmpty == (hour == 31 * 24))
      #expect((user.pendingPhotos[id]?.firstLook != nil) == (hour >= 30 * 24 && hour < 31 * 24))
    }
  }
}
