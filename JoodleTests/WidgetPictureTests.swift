//
//  WidgetPictureTests.swift
//  JoodleTests
//

import CoreGraphics
import Foundation
import SQLite3
import SwiftData
import SwiftUI
import Testing
import os

@testable import Joodle

private let blue: [Int] = [0, 0, 255]

private typealias Log = OSAllocatedUnfairLock<[String]>

extension Log {
  /// Wait up to 10 seconds until `step` was logged `count` times.
  fileprivate func wait(for step: String, count: Int = 1) async throws {
    func isDone() -> Bool { withLock { steps in steps.count { $0 == step } } >= count }
    for _ in 0..<500 where !isDone() { try await Task.sleep(for: .milliseconds(20)) }
    try #require(isDone())
  }
}

extension DoodlePhotoTests {
  @MainActor @Test func aMoodPhotoInTheWeekAndMonthWidgetsHasAOnePointCorner() throws {
    func corner(showsMood: Bool) throws -> CGImage {
      let view = Color.black.frame(width: 38, height: 38)
        .clipShape(PhotoBorder.widgetPhoto(showsMood: showsMood))
        .background(.white)
      let renderer = ImageRenderer(content: view)
      renderer.scale = 20
      return try #require(renderer.cgImage)
    }
    let mood = try corner(showsMood: true)
    #expect(try mood.pixel(atX: 1, y: 1)[0] > 240)
    #expect(try mood.pixel(atX: 7, y: 7)[0] < 15)
    #expect(try corner(showsMood: false).pixel(atX: 1, y: 1)[0] < 15)
  }

  /// The widgets' files of one test.
  private final class WidgetFiles {
    let group = URL.temporaryDirectory.appending(path: UUID().uuidString)
    let store: ModelContainer
    let suite = UUID().uuidString
    let defaults: UserDefaults
    var drawings: URL { group.appending(path: "drawings") }
    var pictures: URL { WidgetPicture.directory(in: group) }

    init(store: ModelContainer) throws {
      self.store = store
      defaults = try #require(UserDefaults(suiteName: suite))
      try FileManager.default.createDirectory(at: group, withIntermediateDirectories: true)
    }

    deinit {
      defaults.removePersistentDomain(forName: suite)
      try? FileManager.default.removeItem(at: group)
    }

    func dropTable(_ table: String) throws {
      let url = try #require(store.configurations.first?.url)
      var database: OpaquePointer?
      try #require(sqlite3_open(url.path, &database) == SQLITE_OK)
      defer { sqlite3_close(database) }
      try #require(sqlite3_exec(database, "DROP TABLE \(table)", nil, nil, nil) == SQLITE_OK)
    }

    @discardableResult
    func save(_ entries: [DayEntry], today: CalendarDate, hasTime: () -> Bool = { true }) throws -> Bool {
      try WidgetHelper.saveWidgetData(
        entries: entries.map(WidgetHelper.EntrySnapshot.init), moodsByDate: [:], to: defaults, drawingsIn: drawings,
        pictures: WidgetPictureWriter(container: store, directory: pictures), today: today.dateString,
        while: hasTime)
    }

    /// Wait up to 10 seconds for the pictures of all `drawings`.
    /// - Returns: Whether they are written.
    @MainActor
    func waitForEveryPicture(of drawings: [Data]) async throws -> Bool {
      func isComplete() -> Bool { drawings.allSatisfy { has(.cell, for: $0) && has(.single, for: $0) } }
      for _ in 0..<500 where !isComplete() { try await Task.sleep(for: .milliseconds(20)) }
      return isComplete()
    }

    /// Return a helper that writes into these files and logs each step.
    func helper(
      log: Log, storageAvailable: @escaping @Sendable () -> Bool = { true },
      backgroundTime: DoodlePhoto.BackgroundTime? = nil, onReload: @escaping @Sendable () -> Void = {}
    ) -> WidgetHelper {
      WidgetHelper(
        storage: { [defaults, group] in
          log.withLock { $0.append("read") }
          guard storageAvailable() else { return nil }
          return .init(defaults: defaults, group: group)
        },
        backgroundTime: backgroundTime ?? { _ in
          log.withLock { $0.append("begin") }
          return { log.withLock { $0.append("end") } }
        },
        reloadTimelines: { _ in
          log.withLock { $0.append("reload") }
          onReload()
        })
    }

    func has(_ size: WidgetPicture, for drawing: Data) -> Bool {
      size.image(for: drawing, pixels: size.rawValue, in: pictures) != nil
    }
  }

  @Test(arguments: WidgetPicture.allCases)
  func theWidgetsGetAKeptPhotoWithoutItsLines(size: WidgetPicture) throws {
    let files = try WidgetFiles(store: try store())
    let drawing = try savedDrawing(.kept, color: blue, in: files.store)
    try files.save([DayEntry(body: "", calendarDate: day, drawingData: drawing)], today: day)
    let picture = try #require(size.image(for: drawing, pixels: 100, in: files.pictures))
    #expect(picture.width == 100)
    // A line crosses the second row.
    for y in [25, 11] {
      let photo = try picture.pixel(atX: 50, y: y)
      #expect(photo[0] < 40 && photo[1] < 40 && photo[2] > 215)
    }
  }

  @Test func eachDoodleOfADayHasItsOwnPicture() throws {
    let files = try WidgetFiles(store: try store())
    let entry = DayEntry(body: "", calendarDate: day, drawingData: nil)
    let colors = [[255, 0, 0], blue]
    let drawings = try colors.map { try savedDrawing(.kept, color: $0, in: files.store) }
    drawings.forEach { entry.appendDoodle(drawingData: $0, thumbnail20: nil, thumbnail200: nil) }
    try files.save([entry], today: day)
    for (drawing, color) in zip(drawings, colors) {
      let picture = try #require(WidgetPicture.single.image(for: drawing, pixels: 100, in: files.pictures))
      let pixel = try picture.pixel(atX: 50, y: 25)
      #expect(pixel.prefix(3).firstIndex { $0 > 215 } == color.firstIndex(of: 255))
    }
  }

  @Test func theWidgetsGetNoPictureOfATracedPhoto() throws {
    let files = try WidgetFiles(store: try store())
    let traced = try savedDrawing(.traced, color: blue, in: files.store)
    let kept = try savedDrawing(.kept, color: blue, in: files.store)
    let days = [DayEntry(body: "", calendarDate: day, drawingData: traced)]
    days[0].appendDoodle(drawingData: kept, thumbnail20: nil, thumbnail200: nil)
    try files.save(days, today: day)
    let names = try FileManager.default.contentsOfDirectory(atPath: files.pictures.path)
    #expect(Set(names) == [WidgetPicture.cell.name(for: kept), WidgetPicture.single.name(for: kept)])
  }

  @Test func aPhotoThatArrivesLateIsReportedAsAChange() throws {
    let files = try WidgetFiles(store: try store())
    let drawing = try drawing(kept, lines: [line])
    let days = [DayEntry(body: "", calendarDate: day, drawingData: drawing)]
    try files.save(days, today: day)
    #expect(!files.has(.cell, for: drawing))
    #expect(try !files.save(days, today: day))

    let context = ModelContext(files.store)
    context.insert(DoodlePhoto(
      photoID: kept.photoID, imageData: try DoodlePhotoJPEG(square: square(64)).data, createdAt: .now, role: "kept"))
    try context.save()
    #expect(try files.save(days, today: day))
    #expect(files.has(.cell, for: drawing))
    #expect(try !files.save(days, today: day))
  }

  @Test func aChangedDoodleGetsANewPictureAndTheOldOneIsRemoved() throws {
    let files = try WidgetFiles(store: try store())
    let old = try savedDrawing(.kept, color: blue, in: files.store)
    let link = try #require(PhotoLink.read(old))
    let new = try drawing(link, lines: [line])
    let entry = DayEntry(body: "", calendarDate: day, drawingData: old)
    try files.save([entry], today: day)
    entry.drawingData = new
    try files.save([entry], today: day)
    #expect(files.has(.single, for: new))
    #expect(!files.has(.single, for: old))
  }

  @Test func aPictureWithLinesInItIsRemoved() throws {
    let files = try WidgetFiles(store: try store())
    let drawing = try savedDrawing(.kept, color: blue, in: files.store)
    let name = WidgetPicture.single.name(for: drawing)
    let old = name.replacingOccurrences(of: "-photo", with: "")
    try #require(old != name)
    try FileManager.default.createDirectory(at: files.pictures, withIntermediateDirectories: true)
    try Data([1]).write(to: files.pictures.appending(path: old))
    try files.save([DayEntry(body: "", calendarDate: day, drawingData: drawing)], today: day)
    let names = try FileManager.default.contentsOfDirectory(atPath: files.pictures.path)
    #expect(Set(names) == [WidgetPicture.cell.name(for: drawing), name])
  }

  @Test func aDeletedPhotoIsReportedAsAChange() throws {
    let files = try WidgetFiles(store: try store())
    let drawing = try savedDrawing(.kept, color: blue, in: files.store)
    let entry = DayEntry(body: "", calendarDate: day, drawingData: drawing)
    try files.save([entry], today: day)
    let context = ModelContext(files.store)
    try context.delete(model: DoodlePhoto.self)
    try context.save()
    #expect(try files.save([entry], today: day))
    #expect(!files.has(.cell, for: drawing))
  }

  @Test func aLargeViewGetsTheWholePicture() throws {
    let files = try WidgetFiles(store: try store())
    let drawing = try savedDrawing(.kept, color: blue, in: files.store)
    try files.save([DayEntry(body: "", calendarDate: day, drawingData: drawing)], today: day)
    let picture = try #require(WidgetPicture.single.image(for: drawing, pixels: 800, in: files.pictures))
    #expect(picture.width == WidgetPicture.single.rawValue)
  }

  @Test func thePicturesStayOutOfTheDeviceBackup() throws {
    let files = try WidgetFiles(store: try store())
    try files.save([], today: day)
    #expect(try files.pictures.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
  }

  @Test func newPicturesComeBeforeTheDrawingsAndOldOnesGoAfterThem() throws {
    let files = try WidgetFiles(store: try store())
    let old = try savedDrawing(.kept, color: blue, in: files.store)
    let new = try savedDrawing(.kept, color: blue, in: files.store)
    try files.save([DayEntry(body: "", calendarDate: day, drawingData: old)], today: day)
    // A file where the folder should be stops the update at the drawings.
    try FileManager.default.removeItem(at: files.drawings)
    try Data().write(to: files.drawings)
    try files.save([DayEntry(body: "", calendarDate: day, drawingData: new)], today: day)
    #expect(files.has(.cell, for: new))
    #expect(files.has(.cell, for: old))
  }

  @Test func aNoteReachesTheWidgetsWhenNoPictureCanBeWritten() throws {
    let files = try WidgetFiles(store: try store())
    let drawing = try savedDrawing(.kept, color: blue, in: files.store)
    try Data().write(to: files.pictures)
    try files.save([DayEntry(body: "Sunny", calendarDate: day, drawingData: drawing)], today: day)
    let list = try #require(files.defaults.data(forKey: "widgetEntries"))
    #expect(String(decoding: list, as: UTF8.self).contains("Sunny"))
  }

  @Test func anExpiredUpdateLeavesThePreviousWidgetDataAlone() throws {
    let files = try WidgetFiles(store: try store())
    let drawing = try savedDrawing(.kept, color: blue, in: files.store)
    try files.save([DayEntry(body: "Sunny", calendarDate: day, drawingData: drawing)], today: day)
    let previous = try #require(files.defaults.data(forKey: "widgetEntries"))
    WidgetMoodStore.save([day.dateString: .good], to: files.defaults)
    try files.save([], today: day, hasTime: { false })
    #expect(WidgetMoodStore.load(from: files.defaults)[day.dateString] == .good)
    #expect(files.defaults.data(forKey: "widgetEntries") == previous)
    #expect(files.has(.cell, for: drawing))
    #expect(try !FileManager.default.contentsOfDirectory(atPath: files.drawings.path).isEmpty)
  }

  @Test func expirationDuringPicturesSkipsTheDrawingsAndEntryList() throws {
    let files = try WidgetFiles(store: try store())
    let drawing = try savedDrawing(.kept, color: blue, in: files.store)
    try files.save([DayEntry(body: "", calendarDate: day, drawingData: drawing)], today: day) {
      !files.has(.cell, for: drawing)
    }
    #expect(files.has(.cell, for: drawing))
    #expect(!FileManager.default.fileExists(atPath: files.drawings.path))
    #expect(files.defaults.data(forKey: "widgetEntries") == nil)
  }

  @Test func expirationDuringDrawingWritesOrRemovalStopsBeforeTheNextFile() throws {
    let files = try WidgetFiles(store: try store())
    let entry = DayEntry(body: "", calendarDate: day, drawingData: Data([1]))
    func count() -> Int { (try? FileManager.default.contentsOfDirectory(atPath: files.drawings.path).count) ?? 0 }
    try files.save([entry], today: day) { count() == 0 }
    #expect(count() == 1)
    try files.save([entry], today: day) { count() < 2 }
    #expect(count() == 2)
    #expect(files.defaults.data(forKey: "widgetEntries") == nil)
    try files.save([], today: day) { count() == 2 }
    #expect(count() == 1)
  }

  @Test func expirationDuringPictureRemovalLeavesTheRest() throws {
    let files = try WidgetFiles(store: try store())
    let writer = try WidgetPictureWriter(container: files.store, directory: files.pictures)
    #expect(throws: CancellationError.self) { try writer.removeAll(except: [], while: { false }) }
    try FileManager.default.createDirectory(at: files.pictures, withIntermediateDirectories: true)
    for name in ["a", "b"] { try Data().write(to: files.pictures.appending(path: name)) }
    func count() -> Int { (try? FileManager.default.contentsOfDirectory(atPath: files.pictures.path).count) ?? 0 }
    #expect(throws: CancellationError.self) { try writer.removeAll(except: []) { count() == 2 } }
    #expect(count() == 1)
  }

  @Test func expirationBeforeTheFirstPictureIsPublishedLeavesNoFile() throws {
    let files = try WidgetFiles(store: try store())
    let drawing = try savedDrawing(.kept, color: blue, in: files.store)
    let entry = WidgetHelper.EntrySnapshot(DayEntry(body: "", calendarDate: day, drawingData: drawing))
    let writer = try WidgetPictureWriter(container: files.store, directory: files.pictures)
    var checks = 0
    let result = writer.write([entry], today: day.dateString) {
      checks += 1
      return checks < 4
    }
    #expect(!result.changed)
    #expect(try FileManager.default.contentsOfDirectory(atPath: files.pictures.path).isEmpty)
  }

  @Test func anEmptyWidgetPictureIsDrawnAgain() throws {
    let files = try WidgetFiles(store: try store())
    let drawing = try savedDrawing(.kept, color: blue, in: files.store)
    let entry = DayEntry(body: "", calendarDate: day, drawingData: drawing)
    try files.save([entry], today: day)
    try Data().write(to: files.pictures.appending(path: WidgetPicture.cell.name(for: drawing)))
    #expect(try files.save([entry], today: day))
    #expect(files.has(.cell, for: drawing))
    #expect(try !files.save([entry], today: day))
  }

  @Test func picturesAreDrawnFromTheLatestDayUntilTheLimitOrAStop() throws {
    let files = try WidgetFiles(store: try store())
    let drawings = try (0..<2).map { _ in try savedDrawing(.kept, color: blue, in: files.store) }
    let entries = zip(["2026-12-21", "2026-12-22"] as [CalendarDate], drawings).map {
      WidgetHelper.EntrySnapshot(DayEntry(body: "", calendarDate: $0, drawingData: $1))
    }
    let writer = try WidgetPictureWriter(container: files.store, directory: files.pictures)
    let first = writer.write(entries, today: day.dateString, limit: 2)
    #expect(first.names.count == 4)
    #expect(files.has(.single, for: drawings[1]))
    #expect(!files.has(.cell, for: drawings[0]))
    #expect(!writer.write(entries, today: day.dateString, while: { false }).changed)
    #expect(!files.has(.cell, for: drawings[0]))
  }

  /// Run `check` with a journal on disk, as the app has, that holds more pictures than an update draws first.
  @MainActor
  private func withManyPictures(_ check: (WidgetFiles, [Data]) async throws -> Void) async throws {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let config = ModelConfiguration(url: folder.appending(path: "journal.store"), cloudKitDatabase: .none)
    let files = try WidgetFiles(store: try ModelContainer(
      for: DayEntry.self, DoodlePhoto.self, DayMood.self, configurations: config))
    let context = files.store.mainContext
    context.autosaveEnabled = false
    let drawings = try (0...WidgetHelper.picturesBeforeDrawings / 2).map { _ in
      try savedDrawing(.kept, color: blue, in: files.store)
    }
    for (index, drawing) in drawings.enumerated() {
      context.insert(DayEntry(body: "", calendarDate: CalendarDate(year: 2026, month: 3, day: index + 1), drawingData: drawing))
    }
    try context.save()
    try await check(files, drawings)
  }

  @MainActor @Test(arguments: ["ZDAYENTRY", "ZDAYMOOD", "ZDOODLEPHOTO"])
  func theJournalStopsBeforeReadingAnUnavailableTable(table: String) async throws {
    try await withManyPictures { files, drawings in
      try files.dropTable(table)
      let beforeMood = 1 + drawings.count
      let allowed = table == "ZDAYENTRY" ? 0 : beforeMood + (table == "ZDAYMOOD" ? 0 : 1)
      var checks = 0
      #expect(throws: CancellationError.self) {
        try WidgetHelper.readJournal(in: files.store, picturesIn: files.pictures) {
          checks += 1
          return checks <= allowed
        }
      }
    }
  }

  @MainActor @Test(arguments: [0, 1])
  func anExpiredBatchDoesNotReloadTheWidgets(completedBatches: Int) async throws {
    try await withManyPictures { files, drawings in
      let log = Log(initialState: [])
      files.helper(log: log).writeWidgetData(
        from: files.store, to: .init(defaults: files.defaults, group: files.group), reload: .always,
        hasTime: {
          if completedBatches == 0 { return files.defaults.data(forKey: "widgetEntries") == nil }
          return (try? FileManager.default.contentsOfDirectory(atPath: files.pictures.path).count) != 2 * drawings.count
        }, isLatest: { true })
      #expect(log.withLock { $0.count } == completedBatches)
    }
  }

  @MainActor @Test func theNewestNoteAndEveryPictureReachTheWidgets() async throws {
    try await withManyPictures { files, drawings in
      files.store.mainContext.insert(DayEntry(body: "Sunny", calendarDate: day))
      let helper = files.helper(log: Log(initialState: []))
      helper.updateWidgetData(in: files.store.mainContext)
      let isComplete = try await files.waitForEveryPicture(of: drawings)
      #expect(isComplete)
      let list = try #require(files.defaults.data(forKey: "widgetEntries"))
      #expect(String(decoding: list, as: UTF8.self).contains("Sunny"))
    }
  }

  @MainActor @Test func anUpdateHoldsBackgroundTimeAndReloadsTheWidgetsAgainAfterTheLastPictures() async throws {
    try await withManyPictures { files, _ in
      let log = Log(initialState: [])
      files.helper(log: log).updateWidgetData(in: files.store.mainContext)
      try await log.wait(for: "end")
      #expect(log.withLock { $0 } == ["begin", "read", "reload", "reload", "end"])
    }
  }

  @MainActor @Test func anUpdateWithoutBackgroundTimeRunsOnceOnTheNextTry() async throws {
    try await withManyPictures { files, drawings in
      let log = Log(initialState: [])
      let isGranted = OSAllocatedUnfairLock(initialState: false)
      let helper = files.helper(log: log, backgroundTime: { _ in
        guard isGranted.withLock({ $0 }) else { return nil }
        log.withLock { $0.append("begin") }
        return { log.withLock { $0.append("end") } }
      })
      helper.updateWidgetData(in: files.store.mainContext)
      isGranted.withLock { $0 = true }
      helper.updateOutdatedWidgetData(in: files.store)
      helper.updateOutdatedWidgetData(in: files.store)
      try await log.wait(for: "end")
      #expect(log.withLock { $0 }.count { $0 == "begin" } == 1)
      #expect(drawings.allSatisfy { files.has(.cell, for: $0) })
    }
  }

  @MainActor @Test(arguments: [false, true])
  func anUpdateStopsWhenItsTimeRunsOutAndGoesOnWithTheNextTry(afterTheFirstPictures: Bool) async throws {
    try await withManyPictures { files, drawings in
      let log = Log(initialState: [])
      let expire = OSAllocatedUnfairLock<(@MainActor @Sendable () -> Void)?>(initialState: nil)
      let helper = files.helper(log: log, backgroundTime: { expired in
        if log.withLock({ $0.isEmpty }) {
          if afterTheFirstPictures { expire.withLock { $0 = expired } } else { expired() }
        }
        return { log.withLock { $0.append("end") } }
      }, onReload: {
        guard let expired = expire.withLock({ $0.take() }) else { return }
        DispatchQueue.main.sync { MainActor.assumeIsolated { expired() } }
      })
      helper.updateWidgetData(in: files.store.mainContext)
      try await log.wait(for: "end")
      let names = try? FileManager.default.contentsOfDirectory(atPath: files.pictures.path)
      #expect(names?.count == (afterTheFirstPictures ? WidgetHelper.picturesBeforeDrawings : nil))
      #expect(log.withLock { $0.contains("read") } == afterTheFirstPictures)

      helper.updateOutdatedWidgetData(in: files.store)
      try await log.wait(for: "end", count: 2)
      #expect(drawings.allSatisfy { files.has(.cell, for: $0) && files.has(.single, for: $0) })
    }
  }

  @MainActor @Test(arguments: [false, true])
  func aMissedReloadWaitsForTheNextSuccessfulUpdate(failReads: Bool) async throws {
    try await withManyPictures { files, _ in
      let seed = Log(initialState: [])
      files.helper(log: seed).updateWidgetData(in: files.store.mainContext)
      try await seed.wait(for: "end")
      let log = Log(initialState: [])
      let helper = files.helper(log: log, storageAvailable: {
        !failReads || log.withLock { $0.count { $0 == "read" } > 1 }
      }, backgroundTime: { expired in
        if log.withLock({ $0.isEmpty }) { expired() }
        return { DispatchQueue.main.async { log.withLock { $0.append("end") } } }
      })
      helper.updateWidgetData(in: files.store.mainContext)
      try await log.wait(for: "end")
      helper.markWidgetDataOutdated()
      if failReads {
        helper.updateOutdatedWidgetData(in: files.store)
        try await log.wait(for: "end", count: 2)
        try await withManyPictures { broken, _ in
          try broken.dropTable("ZDAYENTRY")
          helper.updateOutdatedWidgetData(in: broken.store)
          try await log.wait(for: "end", count: 3)
        }
      }
      let completed = failReads ? 4 : 2
      helper.updateOutdatedWidgetData(in: files.store)
      try await log.wait(for: "end", count: completed)
      #expect(log.withLock { $0.suffix(3) } == ["read", "reload", "end"])
      helper.markWidgetDataOutdated()
      helper.updateOutdatedWidgetData(in: files.store)
      try await log.wait(for: "end", count: completed + 1)
      #expect(log.withLock { $0.count { $0 == "reload" } } == 1)
    }
  }

  @MainActor @Test func anUpdateIsTriedAgainWhenTheLatestChangesCannotBeSaved() async throws {
    try await withManyPictures { files, _ in
      let url = try #require(files.store.configurations.first?.url)
      let store = try ModelContainer(
        for: DayEntry.self, DoodlePhoto.self, DayMood.self,
        configurations: ModelConfiguration(url: url, allowsSave: false, cloudKitDatabase: .none))
      store.mainContext.autosaveEnabled = false
      store.mainContext.insert(DayEntry(body: "Sunny", calendarDate: day))
      let log = Log(initialState: [])
      let helper = files.helper(log: log)
      helper.updateWidgetData(in: store.mainContext)
      helper.updateOutdatedWidgetData(in: store)
      try await log.wait(for: "end", count: 2)
    }
  }

  @MainActor @Test func anUpdateIsTriedAgainWhenTheJournalCannotBeRead() async throws {
    try await withManyPictures { files, _ in
      try files.dropTable("ZDAYENTRY")
      let log = Log(initialState: [])
      let helper = files.helper(log: log)
      helper.updateWidgetData(in: files.store.mainContext)
      try await log.wait(for: "end")
      #expect(!log.withLock { $0 }.contains("reload"))
      // The failure is noted on the main thread after the update.
      try await Task.sleep(for: .milliseconds(100))
      helper.updateOutdatedWidgetData(in: files.store)
      try await log.wait(for: "end", count: 2)
    }
  }

  @MainActor @Test func anUpdateReplacesTheOneThatWaits() async throws {
    try await withManyPictures { files, _ in
      let log = Log(initialState: [])
      let helper = files.helper(log: log)
      helper.scheduleWidgetDataUpdate(in: files.store.mainContext, debounceInterval: 0.1)
      helper.updateWidgetData(in: files.store.mainContext)
      try await Task.sleep(for: .milliseconds(500))
      #expect(log.withLock { $0 }.count { $0 == "begin" } == 1)
    }
  }

  @MainActor @Test func anUpdateIfChangedReloadsTheWidgetsOnlyAfterAChange() async throws {
    try await withManyPictures { files, _ in
      let log = Log(initialState: [])
      let helper = files.helper(log: log)
      let context = files.store.mainContext
      helper.updateWidgetData(in: context)
      try await log.wait(for: "end")
      log.withLock { $0 = [] }
      helper.updateWidgetData(in: context, reload: .ifChanged)
      try await log.wait(for: "end")
      #expect(log.withLock { $0 } == ["begin", "read", "end"])
      let first = CalendarDate(year: 2026, month: 3, day: 1)
      try #require(try DayEntry.records(on: first, in: context).first).deleteAllForSameDate(in: files.store)
      helper.updateWidgetData(in: context, reload: .ifChanged)
      try await log.wait(for: "end", count: 2)
      #expect(log.withLock { $0 }.count { $0 == "reload" } == 1)
    }
  }

  @MainActor @Test func aDeletedDayLeavesTheWidgets() async throws {
    try await withManyPictures { files, drawings in
      let log = Log(initialState: [])
      let helper = files.helper(log: log)
      helper.updateWidgetData(in: files.store.mainContext)
      try await log.wait(for: "end")
      let first = CalendarDate(year: 2026, month: 3, day: 1)
      try #require(try DayEntry.records(on: first, in: files.store.mainContext).first).deleteAllForSameDate(in: files.store)
      helper.updateWidgetData(in: files.store.mainContext)
      try await log.wait(for: "end", count: 2)
      #expect(!files.has(.single, for: drawings[0]) && !files.has(.cell, for: drawings[0]))
      let list = String(decoding: try #require(files.defaults.data(forKey: "widgetEntries")), as: UTF8.self)
      #expect(!list.contains(first.dateString) && list.contains("2026-03-02"))
    }
  }

  @MainActor @Test func aNewerUpdateDoesNotWaitForTheRestOfThePictures() async throws {
    try await withManyPictures { files, drawings in
      let counts = OSAllocatedUnfairLock(initialState: [Int]())
      let bothRequested = DispatchSemaphore(value: 0)
      let helper = WidgetHelper(storage: { [defaults = files.defaults, group = files.group, pictures = files.pictures] in
        let names = try? FileManager.default.contentsOfDirectory(atPath: pictures.path)
        if counts.withLock({ $0.append(names?.count ?? 0); return $0.count }) == 1 { bothRequested.wait() }
        return .init(defaults: defaults, group: group)
      })
      helper.updateWidgetData(in: files.store.mainContext)
      helper.updateWidgetData(in: files.store.mainContext)
      bothRequested.signal()
      let isComplete = try await files.waitForEveryPicture(of: drawings)
      #expect(isComplete)
      #expect(counts.withLock { $0 } == [0, WidgetHelper.picturesBeforeDrawings])
    }
  }

  @Test func onlyDaysASinglePictureWidgetCanShowGetALargePicture() throws {
    let files = try WidgetFiles(store: try store())
    let today: CalendarDate = "2026-12-31"
    let start = try #require(CalendarDate(dateString: "2025-12-01")?.displayDate)
    let days = try (0..<366).map { offset in
      CalendarDate.from(try #require(Calendar.current.date(byAdding: .day, value: offset, to: start)))
    }
    let drawings = try [0, 364, 365].reduce(into: [Int: Data]()) {
      $0[$1] = try savedDrawing(.kept, color: blue, in: files.store)
    }
    let plain = try savedDrawing(nil, color: nil, in: files.store)
    // A day with only a note does not count.
    try files.save(
      [DayEntry(body: "Sunny", calendarDate: "2025-11-30")]
        + days.indices.map { DayEntry(body: "", calendarDate: days[$0], drawingData: drawings[$0] ?? plain) },
      today: today)
    #expect(files.has(.single, for: try #require(drawings[0])))
    #expect(files.has(.single, for: try #require(drawings[364])))
    #expect(files.has(.cell, for: try #require(drawings[365])))
    #expect(!files.has(.single, for: try #require(drawings[365])))
  }

  @Test(arguments: ["2026-03-14", "2026-03-15"])
  func todayAndLaterDaysGetALargePictureWhenTheRandomDaysAreFull(date: String) {
    let earlier = (0..<365).map { String(format: "2025-%03d", $0) }
    #expect(WidgetPicture.singleDays(earlier + [date], today: "2026-03-14").contains(date))
  }

  @Test func randomShowsNoLaterDay() {
    #expect(WidgetPicture.randomDays(["2026-03-15", "2026-03-14", "2026-03-13"], today: "2026-03-14") == ["2026-03-13", "2026-03-14"])
  }
}
