import Foundation
import SwiftData
import Testing
@testable import Joodle

@MainActor final class DoodlePhotoDiskTests {
  private let folder = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
  private let fixture = DoodlePhotoTests()
  private let store: ModelContainer

  init() throws {
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let config = ModelConfiguration(url: folder.appendingPathComponent("Journal.store"), cloudKitDatabase: .none)
    store = try ModelContainer(for: DayEntry.self, DoodlePhoto.self, configurations: config)
    store.mainContext.autosaveEnabled = false
  }

  deinit {
    DoodlePhoto.deletionQueue.sync {}
    try? FileManager.default.removeItem(at: folder)
  }

  @Test func aSecondPhotoSaveDoesNotTrustTheStoreURLsCachedCapacity() throws {
    let url = try #require(store.configurations.first?.url)
    let before = try DoodlePhoto.freeSpace(at: url)
    try Data(repeating: 2, count: 4_194_304).write(to: folder.appendingPathComponent("filler"))
    #expect(try DoodlePhoto.freeSpace(at: url) != before)
  }

  @Test func aPhotoCopyNeedsRoomForTheInterimFileAndTransaction() throws {
    let slot = try fixture.first(store, photo: PhotoLink(role: .traced))
    var kept = try #require(slot.photo)
    kept.role = .kept
    kept.ink = .white
    let size = try #require(fixture.photos(store).first?.imageData?.count)
    let minimum = 2 * size + 1_048_576
    for available: Int? in [nil, minimum - 1] {
      #expect(throws: CocoaError.self) {
        try slot.save(paths: [fixture.line], photo: kept, in: store, freeSpace: { _ in available })
      }
    }
    #expect(try fixture.photos(store).map(\.photoID) == [slot.photo?.photoID.uuidString])
    #expect(try DayEntry.records(on: fixture.day, in: ModelContext(store)).first?.drawingData == slot.data)
    let saved = try slot.save(paths: [fixture.line], photo: kept, in: store, freeSpace: { url in
      #expect(url.deletingLastPathComponent().standardizedFileURL == folder.standardizedFileURL)
      return minimum
    })
    #expect(saved?.photo?.role == .kept)
  }

  @Test func quittingBeforeTheDeletionLeavesTheDoodleWithItsPhotoAndOneUnusedPhoto() throws {
    let slot = try fixture.first(store, photo: PhotoLink(role: .traced))
    var kept = try #require(slot.photo)
    kept.role = .kept
    kept.ink = .white
    try fixture.holdingDeletion {
      _ = try slot.save(paths: [fixture.line], photo: kept, in: store)
      let config = ModelConfiguration(url: folder.appendingPathComponent("Journal.store"), cloudKitDatabase: .none)
      let reopened = try ModelContainer(for: DayEntry.self, DoodlePhoto.self, configurations: config)
      let context = ModelContext(reopened)
      let data = try #require(try DayEntry.records(on: fixture.day, in: context).first?.drawingData)
      #expect(try DoodlePhoto.resolve(data, in: context)?.link.role == .kept)
      #expect(try fixture.storedPhotoCount(reopened) == 2)
    }
  }

  @Test(arguments: [true, false])
  func aPendingNoteSurvivesAnEditOrDeletionOfTheOnlyDoodle(erase: Bool) throws {
    let slot = try fixture.first(store)
    let main = store.mainContext
    let entry = try #require(try DayEntry.records(on: fixture.day, in: main).first)
    entry.body = "pending"
    let lines = erase ? [] : [fixture.line, fixture.line]
    #expect(throws: CocoaError.self) {
      try slot.save(paths: lines, photo: slot.photo, in: store, commit: { context in
        #expect(context === main)
        throw CocoaError(.fileWriteOutOfSpace)
      })
    }
    let original = try #require(try DayEntry.records(on: fixture.day, in: ModelContext(store)).first)
    #expect(original.body.isEmpty)
    #expect(original.drawingData == slot.data)
    #expect(entry.body == "pending")

    let result = try #require(try slot.save(paths: lines, photo: slot.photo, in: store))
    #expect(!main.hasChanges)
    #expect(entry.drawingData == result.data)
    try main.save()
    let saved = try #require(try DayEntry.records(on: fixture.day, in: ModelContext(store)).first)
    #expect(saved.body == "pending")
    #expect(saved.drawingData == result.data)
    #expect(try fixture.photos(store).count == (erase ? 0 : 1))
  }

  @Test func aFailedDayDeletionReportsTheErrorAndKeepsTheNoteAndPhoto() throws {
    let slot = try fixture.first(store)
    let entry = try #require(try DayEntry.records(on: fixture.day, in: store.mainContext).first)
    entry.body = "pending"
    #expect(throws: CocoaError.self) {
      try entry.deleteAllForSameDate(in: store) { context in
        #expect(context === store.mainContext)
        throw CocoaError(.fileWriteOutOfSpace)
      }
    }
    #expect(!store.mainContext.hasChanges)
    #expect(entry.body == "pending")
    #expect(entry.drawingData == slot.data)
    let reader = ModelContext(store)
    let saved = try #require(try DayEntry.records(on: fixture.day, in: reader).first)
    #expect(saved.body == "pending")
    #expect(saved.drawingData == slot.data)
    #expect(try DoodlePhoto.resolve(#require(saved.drawingData), in: reader) != nil)
  }

  @Test func aTrialTracePreservesThePendingNoteAndExistingPhoto() throws {
    let first = try fixture.first(store)
    let main = store.mainContext
    let entry = try #require(try DayEntry.records(on: fixture.day, in: main).first)
    entry.body = "pending"
    let target = try #require(TrialTraceTarget(scene: UUID(), date: fixture.day, year: fixture.day.year, entry: entry))
    let slot = DayEntry.DrawingSlot(date: fixture.day, entry: entry, index: target.index)
    let data = try JSONEncoder().encode([fixture.line])
    _ = try target.save(data, slot: slot, current: target, in: main)
    #expect(entry.doodles.count == 2)
    #expect(!main.hasChanges)
    try main.save()
    let saved = try #require(try DayEntry.records(on: fixture.day, in: ModelContext(store)).first)
    #expect(saved.body == "pending")
    let original = try #require(first.data)
    #expect(saved.doodles.map(\.drawingData) == [original, data])
  }

  @Test(arguments: [true, false])
  func aFailedPlainDrawingEditOrEraseCanBeDiscardedOrRetried(erase: Bool) throws {
    let main = store.mainContext
    let original = try JSONEncoder().encode([fixture.line])
    let entry = DayEntry(body: "note", calendarDate: fixture.day, drawingData: original)
    main.insert(entry)
    try main.save()
    let slot = DayEntry.DrawingSlot(date: fixture.day, entry: entry, index: 0)
    let lines = erase ? [] : [fixture.line, fixture.line]
    #expect(throws: CocoaError.self) {
      try slot.save(paths: lines, photo: nil, in: store, commit: { _ in throw CocoaError(.fileWriteOutOfSpace) })
    }
    #expect(!main.hasChanges)
    #expect(entry.body == "note")
    #expect(entry.drawingData == original)
    try main.save()
    #expect(try DayEntry.records(on: fixture.day, in: ModelContext(store)).map(\.drawingData) == [original])
    let retry = try #require(try slot.save(paths: lines, photo: nil, in: store))
    #expect(entry.drawingData == retry.data)
    #expect(try DayEntry.records(on: fixture.day, in: ModelContext(store)).map(\.drawingData) == [retry.data])
  }
}
