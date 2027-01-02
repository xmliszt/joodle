import Foundation
import SwiftData
import Testing
import os
@testable import Joodle

@MainActor extension DoodlePhotoTests {
  typealias Slot = DayEntry.DrawingSlot

  func first(_ store: ModelContainer, photo: PhotoLink? = nil) throws -> Slot {
    let slot = Slot(date: day, entry: nil, index: 0)
    return try #require(try slot.save(paths: [line], photo: photo ?? kept,
                                      newImage: DoodlePhotoJPEG(square: square(12)), in: store))
  }

  func photos(_ store: ModelContainer) throws -> [DoodlePhoto] {
    DoodlePhoto.finishDeletions()
    return try ModelContext(store).fetch(FetchDescriptor<DoodlePhoto>())
  }

  @Test(arguments: [1, 2, 3])
  func swapTargetsIncludeOnlyAdjacentDoodles(count: Int) {
    let entry = DayEntry(body: "", calendarDate: day)
    entry.setDoodles((0..<count).map { Doodle(drawingData: Data([UInt8($0)])) })
    let expected: [[[Int]]] = [[[]], [[1], [0]], [[1], [0, 2], [1]]]
    for index in 0..<count {
      #expect(entry.swapTargets(for: index).map(\.index) == expected[count - 1][index])
    }
  }

  @Test func swapTargetsExcludeThePlaceholderAndUneditableDays() throws {
    let entry = DayEntry(body: "", calendarDate: day, drawingData: Data([1]))
    #expect(entry.swapTargets(for: 1).isEmpty)
    entry.extraDoodlesData = try JSONEncoder().encode(Array(repeating: entry.doodles[0], count: 3))
    #expect(entry.swapTargets(for: 0).isEmpty)
    entry.dateString = "invalid"
    entry.extraDoodlesData = nil
    entry.appendDoodle(drawingData: Data([4]), thumbnail20: nil, thumbnail200: nil)
    #expect(entry.swapTargets(for: 1).isEmpty)
  }

  @Test(arguments: [(0, 1), (1, 0), (1, 2), (2, 1)])
  func swappingKeepsPhotosAndThumbnailsWithTheirDrawings(pair: (Int, Int)) async throws {
    let store = try store()
    let source = try first(store)
    let entry = try #require(try source.moveSource(in: store.mainContext))
    let trace = PhotoLink(role: .traced, zoom: 1.3, radians: 0.4, dx: 5, dy: 2)
    let extra = Slot(date: day, entry: entry, index: 1)
    let savedExtra = try #require(try extra.save(paths: [line], photo: trace,
      newImage: DoodlePhotoJPEG(square: square(16)), in: store))
    try savedExtra.applyThumbnails(pair.0 == 0 ? Data([5]) : nil, pair.1 == 0 ? Data([6]) : nil, in: store.mainContext)
    entry.drawingThumbnail20 = Data([1])
    entry.drawingThumbnail200 = Data([2])
    entry.appendDoodle(drawingData: try JSONEncoder().encode([line]), thumbnail20: Data([3]), thumbnail200: Data([4]))
    try store.mainContext.save()
    let before = entry.doodles
    let ids = try photos(store).map(\.photoID)
    let neighbor = try #require(entry.swapTargets(for: pair.0).first { $0.index == pair.1 })
    let slot = Slot(date: day, entry: entry, index: pair.0)
    let swapped = try #require(try slot.swap(with: neighbor, in: store))
    let reader = ModelContext(store)
    let saved = try #require(try DayEntry.records(on: day, in: reader).first)
    var expected = before
    expected.swapAt(pair.0, pair.1)
    #expect(saved.drawingBytes == expected.map(\.drawingData))
    #expect(Set(saved.doodles.map(\.id)) == Set(before.map(\.id)))
    #expect(saved.doodles.map(\.thumbnail20) == expected.map(\.thumbnail20))
    #expect(saved.doodles.map(\.thumbnail200) == expected.map(\.thumbnail200))
    let filled = try await swapped.fillMissingPrimaryThumbnails(in: store.mainContext)
    #expect(filled == (pair.0 == 0 || pair.1 == 0))
    #expect(entry.drawingThumbnail20 != nil && entry.drawingThumbnail200 != nil)
    #expect(WidgetHelper.EntrySnapshot(saved).drawings == expected.map(\.drawingData))
    #expect(saved.entryForSharingDoodle(at: pair.1).drawingData == before[pair.0].drawingData)
    #expect(try Set(photos(store).map(\.photoID)) == Set(ids))
  }

  @Test func aFailedSwapRestoresBothDoodlesAndKeepsPendingNotes() throws {
    let store = try store()
    let slot = try first(store)
    let entry = try #require(try slot.moveSource(in: store.mainContext))
    entry.appendDoodle(drawingData: try JSONEncoder().encode([line]), thumbnail20: Data([1]), thumbnail200: Data([2]))
    try store.mainContext.save()
    let before = entry.doodles
    entry.body = "Note"
    let other = Slot(date: day, entry: entry, index: 1)
    #expect(throws: CocoaError.self) {
      _ = try slot.swap(with: other, in: store) { context in
        if entry.doodles != before { throw CocoaError(.fileWriteOutOfSpace) }
        try context.save()
      }
    }
    #expect(entry.doodles == before)
    #expect(try DayEntry.records(on: day, in: ModelContext(store)).first?.body == "Note")
  }

  @Test(arguments: ["source", "neighbor", "duplicate", "nonadjacent"])
  func swapRejectsAChangedPair(change: String) throws {
    let store = try store()
    let slot = try first(store)
    let entry = try #require(try slot.moveSource(in: store.mainContext))
    for value in [1, 2] {
      entry.appendDoodle(drawingData: Data([UInt8(value)]), thumbnail20: Data([1]), thumbnail200: Data([2]))
    }
    try store.mainContext.save()
    let other = Slot(date: day, entry: entry, index: change == "nonadjacent" ? 2 : 1)
    if change == "duplicate" {
      let duplicate = DayEntry(body: "", calendarDate: day)
      duplicate.createdAt = entry.createdAt
      duplicate.setDoodles(entry.doodles)
      store.mainContext.insert(duplicate)
    } else if change != "nonadjacent" {
      entry.updateDoodle(at: change == "source" ? 0 : 1, drawingData: Data([3]), thumbnail20: nil, thumbnail200: nil)
    }
    try store.mainContext.save()
    let before = entry.doodles
    #expect(try slot.swap(with: other, in: store) == nil)
    #expect(entry.doodles == before)
  }

  @Test func editingLinesPreservesAPhotoWithAnUnreadableAngle() throws {
    let store = try store()
    let writer = ModelContext(store)
    var link = kept
    link.radians = 1e20
    let entry = DayEntry(body: "", calendarDate: day, drawingData: try drawing(link))
    let jpeg = try DoodlePhotoJPEG(square: square(12)).data
    writer.insert(entry)
    writer.insert(DoodlePhoto(photoID: link.photoID, imageData: jpeg, createdAt: .now, role: "kept"))
    try writer.save()

    let slot = Slot(date: day, entry: entry, index: 0)
    #expect(slot.photo == nil)
    let edit = try #require(try slot.save(JSONEncoder().encode([line, line]), in: writer))
    let bytes = try #require(edit.data)
    #expect(try JSONDecoder().decode([PathData].self, from: bytes).first?.photo == link)
    #expect(try photos(store).map(\.imageData) == [jpeg])
  }

  @Test func aNewPhotoWithoutLinesWritesNothing() throws {
    let store = try store()
    let slot = Slot(date: day, entry: nil, index: 0)
    let saved = try slot.save(paths: [PathData(points: [])], photo: kept, newImage: DoodlePhotoJPEG(square: square(8)), in: store)
    #expect(saved == nil)
    #expect(try photos(store).isEmpty)
    #expect(try ModelContext(store).fetchCount(FetchDescriptor<DayEntry>()) == 0)
  }

  /// Run `work`, which must not call `photos`, while the deletion of unlinked photos is held back.
  func holdingDeletion(_ work: () throws -> Void) rethrows {
    DoodlePhoto.deletionQueue.suspend()
    defer { DoodlePhoto.deletionQueue.resume() }
    try work()
  }

  func storedPhotoCount(_ store: ModelContainer) throws -> Int {
    try ModelContext(store).fetchCount(FetchDescriptor<DoodlePhoto>())
  }

  @Test func savingDoesNotWaitForItsPhotoToBeDeleted() throws {
    let store = try store()
    let slot = try first(store)
    try holdingDeletion {
      let saved = try slot.save(paths: [line], photo: nil, in: store)
      #expect(saved?.photo == nil)
      #expect(try storedPhotoCount(store) == 1)
    }
    #expect(try photos(store).isEmpty)
  }

  @Test func aSaveLeavesPhotosWaitingForTheirDay() throws {
    let store = try store()
    let slot = try first(store)
    let context = ModelContext(store)
    let waiting = DoodlePhoto(photoID: UUID(), imageData: Data([1]), createdAt: .now, role: "kept")
    context.insert(waiting)
    try context.save()
    _ = try slot.save(paths: [line], photo: nil, in: store)
    #expect(try photos(store).map(\.photoID) == [waiting.photoID])
  }

  @Test func aSaveThatNoLongerFindsItsDoodleLeavesThePhotoOfThatDoodle() throws {
    let store = try store()
    let context = ModelContext(store)
    let id = UUID()
    let link: [String: Any] = ["photoID": id.uuidString, "role": "kept", "version": 2]
    let entry = DayEntry(body: "", calendarDate: day, drawingData: try JSONSerialization.data(
      withJSONObject: [["points": [[1, 2]], "photo": link]]))
    context.insert(entry)
    context.insert(DoodlePhoto(photoID: id, imageData: Data([2]), createdAt: .now, role: "kept"))
    try context.save()
    let slot = Slot(date: day, entry: entry, index: 0)
    context.delete(entry)
    try context.save()
    let saved = try slot.save(paths: [line], photo: kept, newImage: DoodlePhotoJPEG(square: square(8)), in: store)
    let added = try #require(saved?.photo).photoID.uuidString
    #expect(try Set(photos(store).map(\.photoID)) == [id.uuidString, added])
  }

  @Test func aPhotoLinkedAgainBeforeItsDeletionStays() throws {
    let store = try store()
    let slot = try first(store)
    try holdingDeletion {
      _ = try slot.save(paths: [], photo: nil, in: store)
      let context = ModelContext(store)
      context.insert(DayEntry(body: "", calendarDate: "2026-12-23", drawingData: slot.data))
      try context.save()
    }
    #expect(try photos(store).map(\.photoID) == [slot.photo?.photoID.uuidString])
  }

  @Test func aDeletionHoldsBackgroundTimeUntilItIsDone() throws {
    let store = try store()
    let drawing = try unlinkedDrawing(store)
    let calls = OSAllocatedUnfairLock(initialState: [String]())
    try holdingDeletion {
      DoodlePhoto.deleteUnlinkedInBackground([drawing], keeping: nil, in: store) { _ in
        calls.withLock { $0.append("begin") }
        return { calls.withLock { $0.append("end") } }
      }
      let waiting = try storedPhotoCount(store)
      #expect(waiting == 1 && calls.withLock { $0 } == ["begin"])
    }
    #expect(try photos(store).isEmpty)
    #expect(calls.withLock { $0 } == ["begin", "end"])
  }

  @Test func aDeletionWithoutBackgroundTimeLeavesThePhoto() throws {
    let store = try store()
    let drawing = try unlinkedDrawing(store)
    DoodlePhoto.deleteUnlinkedInBackground([drawing], keeping: nil, in: store) { _ in nil }
    #expect(try photos(store).count == 1)
  }

  @Test func aDeletionWhoseBackgroundTimeEndsLeavesThePhoto() throws {
    let store = try store()
    let drawing = try unlinkedDrawing(store)
    DoodlePhoto.deleteUnlinkedInBackground([drawing], keeping: nil, in: store) { expired in
      expired()
      return {}
    }
    #expect(try photos(store).count == 1)
  }

  /// Store a photo that no day links and return the drawing that linked it.
  private func unlinkedDrawing(_ store: ModelContainer) throws -> Data {
    let drawing = try #require(try first(store).data)
    let context = ModelContext(store)
    try context.delete(model: DayEntry.self)
    try context.save()
    return drawing
  }

  @Test func deletingADaySavesBeforeRemovingItsPhotos() throws {
    let store = try store()
    _ = try first(store)
    try holdingDeletion {
      try #require(try DayEntry.records(on: day, in: store.mainContext).first).deleteAllForSameDate(in: store)
      #expect(try ModelContext(store).fetchCount(FetchDescriptor<DayEntry>()) == 0)
      #expect(try storedPhotoCount(store) == 1)
    }
    #expect(try photos(store).isEmpty)
  }

  @Test func editingPlacementPreservesThePhotoAndOnlyTheFirstStrokeCarriesIt() throws {
    let store = try store()
    let slot = try first(store)
    var link = try #require(slot.photo)
    #expect(link.zoom == kept.zoom && link.radians == kept.radians)
    #expect(link.dx == 3 && link.dy == -2)
    link.dx = 5
    let adjusted = try #require(try slot.save(paths: [line], photo: link, in: store))
    #expect(adjusted.photo == link)
    var other = line
    other.photo = kept
    let edited = try #require(try adjusted.save(paths: [line, other], photo: link, in: store))
    let paths = try JSONDecoder().decode([PathData].self, from: #require(edited.data))
    #expect(paths.map(\.photo) == [link, nil])
    #expect(try photos(store).map(\.photoID) == [slot.photo?.photoID.uuidString])
  }

  @Test func changingRoleCopiesTheJPEGAndOnlyKeptPhotosResolveOutsideTheEditor() throws {
    let store = try store()
    var slot = try first(store, photo: PhotoLink(role: .traced))
    let original = try #require(try photos(store).first?.imageData)
    var roles = ["traced"]
    for role in [PhotoLink.Role.kept, .traced] {
      let previous = try #require(slot.photo)
      var next = previous
      next.role = role
      slot = try #require(try slot.save(paths: [line], photo: next, in: store))
      #expect(slot.photo?.photoID != previous.photoID)
      roles.append(role.rawValue)
      #expect(try photos(store).compactMap(\.role).sorted() == roles.sorted())
      let bytes = try #require(slot.data)
      let context = ModelContext(store)
      #expect(try DoodlePhoto.resolve(bytes, in: context, editing: true)?.imageData == original)
      #expect(try DoodlePhoto.resolve(bytes, in: context)?.imageData == (role == .kept ? original : nil))
    }
  }

  @Test func aFailedReplacementLeavesNoPendingChanges() throws {
    let store = try store()
    let slot = try first(store)
    let jpeg = try DoodlePhotoJPEG(square: square(32))
    #expect(throws: CocoaError.self) {
      try slot.save(paths: [line], photo: kept, newImage: jpeg, in: store, commit: { writer in
        #expect(writer === store.mainContext)
        throw CocoaError(.fileWriteUnknown)
      })
    }
    #expect(!store.mainContext.hasChanges)
    #expect(try DayEntry.records(on: day, in: ModelContext(store)).first?.drawingData == slot.data)
    #expect(try photos(store).map(\.photoID) == [slot.photo?.photoID.uuidString])
    let saved = try #require(try slot.save(paths: [line], photo: slot.photo, newImage: jpeg, in: store))
    #expect(saved.photo?.photoID != slot.photo?.photoID)
    #expect(try photos(store).first { $0.photoID == saved.photo?.photoID.uuidString }?.imageData == jpeg.data)
    _ = try saved.save(paths: [line], photo: nil, in: store)
    #expect(try photos(store).map(\.photoID) == [slot.photo?.photoID.uuidString])
    #expect(try DayEntry.records(on: day, in: ModelContext(store)).first?.doodleCount == 1)
  }

  @Test func aMissingPhotoKeepsItsLinkButCannotChangeRoleOrBorrowAnotherID() throws {
    let store = try store()
    let slot = try first(store)
    let context = ModelContext(store)
    context.delete(try #require(context.fetch(FetchDescriptor<DoodlePhoto>()).first))
    try context.save()
    let edited = try #require(try slot.save(paths: [line, line], photo: slot.photo, in: store))
    #expect(edited.photo == slot.photo)
    let link = try #require(edited.photo)
    for invalid in [kept, PhotoLink(photoID: link.photoID, role: .traced)] {
      #expect(throws: Slot.PhotoError.self) { try edited.save(paths: [line], photo: invalid, in: store) }
    }
  }

  @Test func aDeleteConfirmationDoesNotEraseTheReplacement() throws {
    let store = try store()
    let old = try first(store)
    let edited = try #require(try old.save(paths: [line, line], photo: old.photo, in: store))
    #expect(throws: Slot.PhotoError.staleDrawing) { try old.save(paths: [], photo: nil, in: store) }
    #expect(throws: Slot.PhotoError.staleDrawing) { try old.deleteDoodle(in: store) }
    #expect(try DayEntry.records(on: day, in: ModelContext(store)).first?.drawingData == edited.data)
    #expect(try photos(store).count == 1)
    try edited.deleteDoodle(in: store)
    try edited.deleteDoodle(in: store)
    #expect(try DayEntry.records(on: day, in: ModelContext(store)).isEmpty)
  }

  @Test(arguments: [true, false])
  func concurrentEditsKeepBothDrawingsAndCopyAvailablePixelsWithANewID(fullDay: Bool) throws {
    let store = try store()
    let old = try first(store)
    let other = try #require(try old.save(paths: [line, line], photo: old.photo, in: store))
    if fullDay {
      let context = ModelContext(store)
      let entry = try #require(try DayEntry.records(on: day, in: context).first)
      for count in 4...5 {
        let bytes = try JSONEncoder().encode(Array(repeating: line, count: count))
        #expect(entry.appendDoodle(drawingData: bytes, thumbnail20: nil, thumbnail200: nil))
      }
      try context.save()
    }
    let saved = try #require(try old.save(paths: [line, line, line], photo: old.photo, in: store))
    let reader = ModelContext(store)
    let records = try DayEntry.records(on: day, in: reader)
    #expect(records.count == 2)
    #expect(records.contains { $0.drawingData == other.data })
    #expect(records.contains { $0.drawingData == saved.data })
    let noon = try #require(DayEntry.stringToDate(day.dateString))
    for (index, row) in records.enumerated() { row.createdAt = noon.addingTimeInterval(Double(index)) }
    #expect(DayEntry.canMerge(records) == !fullDay)
    #expect(try photos(store).count == 2)
    let originalData = try #require(other.data)
    let copyData = try #require(saved.data)
    let initial = try #require(try DoodlePhoto.resolve(originalData, in: reader))
    let copied = try #require(try DoodlePhoto.resolve(copyData, in: reader))
    #expect(initial.link.photoID != copied.link.photoID)
    #expect(initial.imageData == copied.imageData)
    #expect(try JSONDecoder().decode([PathData].self, from: copyData).count == 3)
  }

  @Test func aConcurrentEditAfterRemovalKeepsJustTheNewLines() throws {
    let store = try store()
    let old = try first(store)
    _ = try old.save(paths: [], photo: nil, in: store)
    #expect(try photos(store).isEmpty)
    let saved = try #require(try old.save(paths: [line, line], photo: old.photo, in: store))
    #expect(saved.photo == nil)
    #expect(try JSONDecoder().decode([PathData].self, from: #require(saved.data)).count == 2)
    #expect(try photos(store).isEmpty)
  }

  @Test func duplicateRowsResolveWithTheRightRoleAndRetireTogether() throws {
    let store = try store()
    let context = ModelContext(store)
    var stroke = line
    stroke.photo = kept
    let bytes = try JSONEncoder().encode([stroke])
    let entry = DayEntry(body: "", calendarDate: day, drawingData: bytes)
    context.insert(entry)
    let jpeg = try DoodlePhotoJPEG(square: square(12)).data
    for (role, pixels) in [("traced", Data([1])), ("kept", Data([0])), ("kept", jpeg), ("kept", jpeg)] {
      context.insert(DoodlePhoto(photoID: kept.photoID, imageData: pixels, createdAt: .now, role: role))
    }
    try context.save()
    #expect(try DoodlePhoto.resolve(bytes, in: context)?.imageData == jpeg)
    try entry.deleteAllForSameDate(in: store)
    #expect(try photos(store).isEmpty)
  }

  @Test func identicalInkOnTwoPhotosSurvivesMergePromotionAndMovingAnExtra() throws {
    let store = try store()
    let a = try first(store)
    let b = try first(store)
    let context = ModelContext(store)
    let rows = try DayEntry.records(on: day, in: context)
    let noon = try #require(DayEntry.stringToDate(day.dateString))
    for (index, row) in rows.enumerated() { row.createdAt = noon.addingTimeInterval(Double(index)) }
    #expect(DayEntry.mergeSelectedDuplicates(rows, in: context))
    let source = try #require(try DayEntry.records(on: day, in: context).first)
    let original = source.doodles.map(\.drawingData)
    #expect(Set(original) == Set([a.data, b.data].compactMap { $0 }))
    let next = CalendarDate(year: 2026, month: 12, day: 23)
    let target = DayEntry(body: "", calendarDate: next, drawingData: original[0])
    context.insert(target)
    let extra = Slot(date: day, entry: source, index: 1)
    let moving = try #require(try extra.moveSource(in: context))
    #expect(target.appendDoodle(drawingData: moving.doodles[1].drawingData, thumbnail20: nil, thumbnail200: nil))
    moving.removeDoodle(at: 1)
    try context.save()

    let primary = Slot(date: next, entry: target, index: 0)
    _ = try primary.save(paths: [], photo: nil, in: store)
    let promoted = try #require(try DayEntry.records(on: next, in: ModelContext(store)).first)
    #expect(promoted.drawingData == original[1])
    #expect(try photos(store).count == 2)
    try source.deleteAllForSameDate(in: store)
    #expect(try photos(store).map(\.photoID) == [extra.photo?.photoID.uuidString])
    _ = try Slot(date: next, entry: promoted, index: 0).save(paths: [], photo: nil, in: store)
    #expect(try photos(store).isEmpty)
  }

  @Test func deletingADayKeepsUnknownRolesAndPhotosWaitingForAnotherDay() throws {
    let store = try store()
    let slot = try first(store)
    _ = try first(store)
    let context = ModelContext(store)
    let id = try #require(slot.photo?.photoID)
    let linked = String(decoding: try #require(slot.data), as: UTF8.self)
    let future = Data(linked.replacingOccurrences(of: "\"kept\"", with: "\"future\"").utf8)
    context.insert(DayEntry(body: "", calendarDate: day, drawingData: future))
    context.insert(DoodlePhoto(photoID: id, imageData: nil, createdAt: .now, role: "future"))
    context.insert(DoodlePhoto(photoID: UUID(), imageData: nil, createdAt: .now, role: "kept"))
    try context.save()
    let entry = try #require(try DayEntry.records(on: day, in: context).first)
    try entry.deleteAllForSameDate(in: store)
    #expect(try photos(store).compactMap(\.role).sorted() == ["future", "kept"])
  }

  @Test func aFutureDrawingCanStillReferenceTheSamePhoto() throws {
    let store = try store()
    let slot = try first(store)
    var next = line
    next.photo = slot.photo
    next.photo?.version = 2
    let context = ModelContext(store)
    let bytes = try JSONEncoder().encode([next])
    context.insert(DayEntry(body: "", calendarDate: "2026-12-23", drawingData: bytes))
    try context.save()
    _ = try slot.save(paths: [], photo: nil, in: store)
    #expect(try DayEntry.records(on: day, in: ModelContext(store)).isEmpty)
    #expect(try photos(store).map(\.photoID) == [slot.photo?.photoID.uuidString])
    let future = try #require(try DayEntry.records(on: "2026-12-23", in: ModelContext(store)).first)
    try future.deleteAllForSameDate(in: store)
    #expect(try photos(store).isEmpty)
  }

  @MainActor @Test func revisitingOnboardingRetiresThePhotoOnlyOnSuccess() throws {
    let store = try store()
    let slot = try first(store)
    let context = ModelContext(store)
    let data = try JSONEncoder().encode([line])
    let existing = try #require(try DayEntry.records(on: day, in: context).first)
    existing.body = "pending"
    #expect(throws: CocoaError.self) {
      try OnboardingViewModel.persistDrawing(data, context: context, date: day, premium: true,
        limit: 7, revisit: true) { _ in throw CocoaError(.fileWriteUnknown) }
    }
    #expect(!context.hasChanges)
    #expect(existing.body == "pending")
    #expect(existing.drawingData == slot.data)
    #expect(try photos(store).count == 1)
    #expect(try DayEntry.records(on: day, in: ModelContext(store)).first?.drawingData == slot.data)
    try holdingDeletion {
      _ = try OnboardingViewModel.persistDrawing(data, context: context, date: day, premium: true, limit: 7, revisit: true)
      #expect(try storedPhotoCount(store) == 1)
    }
    #expect(existing.drawingData == data)
    try context.save()
    let saved = try #require(try DayEntry.records(on: day, in: ModelContext(store)).first)
    #expect(saved.body == "pending")
    #expect(saved.drawingData == data)
    #expect(try photos(store).isEmpty)
  }

  @Test func unreadableOrExcessDoodlesPreventPhotoDeletion() throws {
    let plain = try JSONEncoder().encode([line])
    let extras = (0..<DayEntry.maxDoodlesPerDay).map { _ in Doodle(drawingData: plain) }
    let overLimit = try JSONEncoder().encode(extras)
    let atLimit = try JSONEncoder().encode(extras.dropLast())
    for (data, remaining) in [(Data([1]), 1), (overLimit, 1), (atLimit, 0)] {
      let store = try store()
      let slot = try first(store)
      let context = ModelContext(store)
      let damaged = DayEntry(body: "", calendarDate: "2026-12-23", drawingData: plain)
      damaged.extraDoodlesData = data
      context.insert(damaged)
      try context.save()
      _ = try slot.save(paths: [], photo: nil, in: store)
      #expect(try photos(store).count == remaining)
    }
  }

  @Test func erasingBeforeBackgroundingKeepsThePhotoAvailableForUndo() throws {
    let store = try store()
    let slot = try first(store)
    #expect(!slot.canSaveInBackground(hasLines: false))
    #expect(slot.canSaveInBackground(hasLines: true))
    let plain = DayEntry(body: "", calendarDate: day, drawingData: try JSONEncoder().encode([line]))
    #expect(Slot(date: day, entry: plain, index: 0).canSaveInBackground(hasLines: false))
    let saved = try #require(try slot.save(paths: [line, line], photo: slot.photo, in: store))
    #expect(saved.photo == slot.photo)
    #expect(try photos(store).count == 1)
    #expect(try DoodlePhoto.resolve(#require(saved.data), in: ModelContext(store)) != nil)
  }

  @Test(arguments: ["kept", "future", "structured"])
  func editingLinesPreservesEveryFieldOfAnUnknownPhotoUntilDeletion(role: String) throws {
    let store = try store()
    let writer = ModelContext(store)
    let id = UUID()
    var link: [String: Any] = ["photoID": id.uuidString, "role": role, "version": role == "kept" ? 2 : 1,
                                "zoom": 1, "dx": 0, "dy": 1, "radians": 0, "ink": "white",
                                "new": ["nested": [1, 2, 3]]]
    if role == "structured" { link["role"] = ["kind": "kept"] }
    let encoded = try JSONSerialization.data(withJSONObject: [["points": [[1, 2]], "photo": link]])
    let json = String(decoding: encoded, as: UTF8.self)
    let data = Data(json.replacingOccurrences(of: #""photo""#, with: #""\u0070hoto""#).utf8)
    let entry = DayEntry(body: "", calendarDate: day, drawingData: data)
    writer.insert(entry)
    writer.insert(DoodlePhoto(photoID: id, imageData: Data([2]), createdAt: .now, role: role))
    try writer.save()
    let slot = Slot(date: day, entry: entry, index: 0)
    #expect(slot.photo == nil)
    #expect(!slot.canSaveInBackground(hasLines: false))
    let edit = try #require(try slot.save(JSONEncoder().encode([line, line]), in: writer))
    let bytes = try #require(edit.data)
    let paths = try #require(try JSONSerialization.jsonObject(with: bytes) as? [[String: Any]])
    #expect(paths.count == 2)
    #expect((paths.first?["photo"] as? NSDictionary) == link as NSDictionary)
    #expect(try photos(store).map(\.photoID) == [id.uuidString])
    _ = try edit.save(nil, in: writer)
    #expect(try photos(store).count == (role == "kept" ? 0 : 1))
  }

  @Test func bothWideAndNestedDrawingsCanProtectTheLastLink() throws {
    let nested = #"[{"more":{"photoID":"\#(UUID().uuidString)"},"photo":{"photoID":"\#(kept.photoID)","role":{"kind":"kept"}}}]"#
    #expect(try DoodlePhoto.Reference.read(Data(nested.utf8))?.photoID == kept.photoID)
    var stroke = line
    stroke.photo = kept
    let bytes = try JSONEncoder().encode([stroke])
    #expect(try DoodlePhoto.Reference.read(bytes)?.photoID == kept.photoID)
    let wide = try #require(String(decoding: bytes, as: UTF8.self).data(using: .utf16))
    #expect(try DoodlePhoto.Reference.read(wide)?.photoID == kept.photoID)
  }

  @Test func aConflictingEditStillCarriesTheUnrecognizedLink() throws {
    let store = try store()
    var stroke = line
    stroke.photo = kept
    stroke.photo?.version = 2
    let data = try JSONEncoder().encode([stroke])
    let writer = ModelContext(store)
    let entry = DayEntry(body: "", calendarDate: day, drawingData: data)
    writer.insert(entry)
    try writer.save()
    let slot = Slot(date: day, entry: entry, index: 0)
    entry.drawingData = try JSONEncoder().encode([line])
    try writer.save()
    #expect(throws: Slot.PhotoError.staleDrawing) { try slot.save(nil, in: writer) }
    let saved = try #require(try slot.save(paths: [line, line], photo: nil, in: store))
    let paths = try JSONDecoder().decode([PathData].self, from: #require(saved.data))
    #expect(paths.first?.photo == stroke.photo)
    #expect(try DayEntry.records(on: day, in: ModelContext(store)).count == 2)
  }

  @Test(arguments: [true, false])
  func aLowercaseOrEscapedPhotoIDStillProtectsTheSharedPhoto(escaped: Bool) throws {
    let store = try store()
    let slot = try first(store)
    let id = try #require(slot.photo?.photoID.uuidString)
    let original = String(decoding: try #require(slot.data), as: UTF8.self)
    let spelling = escaped
      ? original.replacingOccurrences(of: "photoID", with: #"\u0070hotoID"#)
      : original.replacingOccurrences(of: id, with: id.lowercased())
    let bytes = Data(spelling.utf8)
    let context = ModelContext(store)
    context.insert(DayEntry(body: "", calendarDate: "2026-12-25", drawingData: bytes))
    try context.save()
    _ = try slot.save(paths: [], photo: nil, in: store)
    #expect(try photos(store).count == 1)
    #expect(try DoodlePhoto.resolve(bytes, in: ModelContext(store)) != nil)
  }

  @Test func anExplicitReplacementTakesPrecedenceOverAnUnknownPhoto() throws {
    let store = try store()
    let context = ModelContext(store)
    var stroke = line
    stroke.photo = kept
    stroke.photo?.version = 2
    let entry = DayEntry(body: "", calendarDate: day, drawingData: try JSONEncoder().encode([stroke]))
    context.insert(entry)
    try context.save()
    let slot = Slot(date: day, entry: entry, index: 0)
    let jpeg = try DoodlePhotoJPEG(square: square(12))
    let saved = try #require(try slot.save(paths: [line], photo: kept, newImage: jpeg, in: store))
    let data = try #require(saved.data)
    #expect(try DoodlePhoto.resolve(data, in: ModelContext(store))?.imageData == jpeg.data)
  }
}
