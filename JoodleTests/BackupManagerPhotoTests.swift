import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import Foundation
import SwiftData
import os
import Testing
@testable import Joodle

final class BackupManagerPhotoTests {
  private let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
  private let day: CalendarDate = "2026-12-30"
  private let manager = BackupManager.shared
  private let kept = PhotoLink(role: .kept, zoom: 2, radians: 0.4, dx: 11, dy: -7)
  private let traced = PhotoLink(role: .traced)
  private let context: ModelContext
  private let jpeg: Data
  private var files: BackupPhotoFiles { BackupPhotoFiles(directory: directory) }

  init() throws {
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let configuration = ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
    context = ModelContext(try ModelContainer(for: DayEntry.self, DayMood.self, DoodlePhoto.self,
                                              configurations: configuration))
    let bitmap = try #require(CGContext(data: nil, width: 12, height: 12, bitsPerComponent: 8, bytesPerRow: 0,
      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
    jpeg = try DoodlePhotoJPEG(square: #require(bitmap.makeImage())).data
  }

  deinit { try? FileManager.default.removeItem(at: directory) }

  private func drawing(_ photo: PhotoLink?) throws -> Data {
    var line = PathData(points: [.zero, CGPoint(x: 14, y: 20)])
    line.photo = photo
    return try JSONEncoder().encode([line])
  }

  private func addPhoto(_ link: PhotoLink, role: String = "kept", data: Data? = nil) {
    context.insert(DoodlePhoto(photoID: link.photoID, imageData: data ?? jpeg, createdAt: .now, role: role))
  }

  @Test(arguments: ["Joodle_Data_Backup_keep", "Joodle_Moods_Backup_1.JSON"])
  func aRenamedBackupProtectsItsPhotos(name: String) throws {
    addPhoto(kept)
    let copy = directory.appendingPathComponent(name)
    try FileManager.default.moveItem(at: backUp([kept]), to: copy)
    #expect(try manager.listBackups(in: directory).map(\.url.lastPathComponent) == [name])
    try files.prune(prefix: BackupManager.backupFilePrefix, now: .now)
    try files.prune(prefix: BackupManager.backupFilePrefix, now: .now.addingTimeInterval(31 * 86400))
    #expect(try manager.prepareRestore(from: copy, into: journal()).missingPhotoCount == 0)
  }

  @Test(arguments: [("Joodle_Data_Backup_keep", Data([0])), (".Joodle_Moods_Backup_keep.icloud", Data("[]".utf8))])
  func anUnreadableRenamedCopyStopsPhotoRemoval(name: String, contents: Data) throws {
    addPhoto(kept)
    try manager.deleteBackup(at: backUp([kept]))
    try files.prune(now: .now)
    try contents.write(to: directory.appendingPathComponent(name))
    #expect(throws: (any Error).self) {
      try files.prune(prefix: BackupManager.backupFilePrefix, now: .now.addingTimeInterval(31 * 86400))
    }
    #expect(try Data(contentsOf: files.url(for: kept.photoID)) == jpeg)
  }

  @Test func retentionCountsOnlyTheNamesJoodleWritesAndNeverRemovesFoldersOrLinks() throws {
    let fm = FileManager.default
    let prefix = BackupManager.backupFilePrefix
    let folder = directory.appendingPathComponent(prefix + "1.json", isDirectory: true)
    let link = directory.appendingPathComponent(prefix + "2.json")
    try fm.createDirectory(at: folder, withIntermediateDirectories: false)
    let note = folder.appendingPathComponent("note")
    try jpeg.write(to: note)
    try fm.createSymbolicLink(at: link, withDestinationURL: note)
    #expect(try manager.listBackups(in: directory).isEmpty)
    for url in [folder, link] {
      #expect(throws: (any Error).self) { try manager.deleteBackup(at: url) }
    }
    let names = ["keep.json", "02.json", "3.JSON", "4.txt", "5 2.json", "-6.json", "7", "\(UInt.max).json"]
    for name in names { try Data("[]".utf8).write(to: directory.appendingPathComponent(prefix + name)) }
    for second in 10...17 { _ = try backUp([], now: Date(timeIntervalSince1970: Double(second))) }
    let listed = try manager.listBackups(in: directory).map(\.url.lastPathComponent)
    #expect(listed.count == names.count + 7)
    #expect(names.allSatisfy { listed.contains(prefix + $0) })
    #expect(try Data(contentsOf: link) == jpeg)
  }

  @Test func cleanupDoesNotFollowALinkToAnotherPhotoFolder() throws {
    addPhoto(kept)
    try manager.deleteBackup(at: backUp([kept]))
    let photo = files.url(for: kept.photoID)
    let other = directory.appendingPathComponent("Other")
    try FileManager.default.moveItem(at: photo.deletingLastPathComponent(), to: other)
    try FileManager.default.createSymbolicLink(at: photo.deletingLastPathComponent(), withDestinationURL: other)
    #expect(throws: CocoaError.self) {
      try files.prune(now: .now)
    }
    #expect(try files.write([kept.photoID], from: context.container) == 1)
    #expect(try Data(contentsOf: photo) == jpeg)
  }

  @Test func tracedLinksAreRemovedFromEitherSlotWithoutChangingTheJournal() throws {
    for (first, second) in [(kept, traced), (traced, kept)] {
      let entry = DayEntry(body: "note", calendarDate: day, drawingData: try drawing(first))
      entry.appendDoodle(drawingData: try drawing(second), thumbnail20: Data([1]), thumbnail200: nil)
      let data = try manager.serializeEntries([entry], moods: [])
      let rows = try JSONDecoder().decode([DayEntryDTO].self, from: data)
      let again = try JSONDecoder().decode([DayEntryDTO].self, from: manager.serializeEntries([entry], moods: []))
      #expect(rows.first?.drawingData == again.first?.drawingData && rows.first?.extraDoodlesData == again.first?.extraDoodlesData)
      let primary = try #require(rows.first?.drawingData)
      let extras = try JSONDecoder().decode([Doodle].self, from: #require(rows.first?.extraDoodlesData))
      #expect(extras.first?.id == entry.doodles.last?.id)
      #expect(extras.first?.thumbnail20 == Data([1]))
      for (index, bytes) in [primary, try #require(extras.first?.drawingData)].enumerated() {
        let original = entry.doodles[index].drawingData
        let link = try #require(PhotoLink.read(original))
        if link.role == .kept {
          #expect(bytes == original)
        } else {
          #expect(PhotoLink.read(bytes) == nil)
          #expect(try JSONDecoder().decode([PathData].self, from: bytes).first?.points == [.zero, CGPoint(x: 14, y: 20)])
        }
      }
    }
  }

  @Test func aSharedJPEGIsWrittenOnceAndRecreatedIfMissing() throws {
    addPhoto(kept)
    try context.save()
    let file = files.url(for: kept.photoID)
    try files.write([kept.photoID], from: context.container)
    #expect(try Data(contentsOf: file) == jpeg)
    let date = Date(timeIntervalSince1970: floor(Date.now.timeIntervalSince1970) - 600)
    try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
    try files.write([kept.photoID], from: nil)
    #expect(try file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate == date)
    try FileManager.default.removeItem(at: file)
    try files.write([kept.photoID], from: context.container)
    #expect(try Data(contentsOf: file) == jpeg)
  }

  @Test(arguments: ["missing", "traced", "future", "damaged"])
  func anUnavailableKeptPhotoIsNeverCopied(reason: String) throws {
    switch reason {
    case "missing": break
    case "damaged": addPhoto(kept, data: jpeg.prefix(jpeg.count / 2) + jpeg.suffix(2))
    default: addPhoto(kept, role: reason)
    }
    try context.save()
    #expect(try files.write([kept.photoID], from: context.container) == 1)
    #expect(!FileManager.default.fileExists(atPath: files.url(for: kept.photoID).path))
  }

  @Test func aDirectoryCannotStandInForAJPEG() throws {
    addPhoto(kept)
    try context.save()
    let folder = files.url(for: kept.photoID)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    #expect(try files.write([kept.photoID], from: context.container) == 1)
    #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).isEmpty)
  }

  private func backUp(_ links: [PhotoLink], now: Date = .now) throws -> URL {
    let entry = DayEntry(body: "from backup", calendarDate: day)
    for link in links {
      entry.appendDoodle(drawingData: try drawing(link), thumbnail20: nil, thumbnail200: nil)
    }
    context.insert(entry)
    try context.save()
    return try #require(try manager.writeBackup([entry], moods: [], to: directory, now: now)).url
  }

  @Test func onlyKeptPhotosAppearOnDiskAndOncePerID() throws {
    addPhoto(kept)
    addPhoto(traced, role: "traced")
    let url = try backUp([traced, kept, kept])
    let data = try Data(contentsOf: url)
    let rows = try JSONDecoder().decode([DayEntryDTO].self, from: data)
    let row = try #require(rows.first)
    #expect(PhotoLink.read(try #require(row.drawingData)) == nil)
    let extras = try JSONDecoder().decode([Doodle].self, from: #require(row.extraDoodlesData))
    #expect(extras.compactMap { PhotoLink.read($0.drawingData) } == [kept, kept])
    let file = files.url(for: kept.photoID)
    #expect(try FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path) == [file.lastPathComponent])
    #expect(try Data(contentsOf: file) == jpeg)
    #expect(try manager.listBackups(in: directory).map(\.url.lastPathComponent) == [url.lastPathComponent])
  }

  @Test func aPhotoFolderThatCannotBeWrittenDoesNotBlockTheJournal() throws {
    addPhoto(kept)
    try Data([0]).write(to: files.url(for: kept.photoID).deletingLastPathComponent())
    let url = try backUp([kept])
    let rows = try JSONDecoder().decode([DayEntryDTO].self, from: Data(contentsOf: url))
    #expect(rows.first?.drawingData.flatMap(PhotoLink.read) == kept)
  }

  @Test func partialBackupsKeepLinksAndRetryEachMissingPhotoOnce() throws {
    let second = PhotoLink(role: .kept)
    let third = PhotoLink(role: .kept)
    addPhoto(kept)
    let empty = DoodlePhoto(photoID: second.photoID, imageData: nil, createdAt: .now, role: "kept")
    context.insert(empty)
    let entry = DayEntry(body: "note", calendarDate: day, drawingData: try drawing(kept))
    for link in [second, third] {
      entry.appendDoodle(drawingData: try drawing(link), thumbnail20: nil, thumbnail200: nil)
    }
    let other = DayEntry(body: "other", calendarDate: "2026-12-29", drawingData: try drawing(third))
    other.extraDoodlesData = Data([7])
    context.insert(entry)
    context.insert(other)
    try context.save()
    let result = try #require(try manager.writeBackup([entry, other], moods: [], to: directory))
    #expect(result.missingPhotoCount == 2)
    let rows = try JSONDecoder().decode([DayEntryDTO].self, from: Data(contentsOf: result.url))
    #expect(rows.map(\.body) == ["note", "other"])
    #expect(rows.first?.extraDoodlesData == entry.extraDoodlesData)
    #expect(rows.last?.extraDoodlesData == other.extraDoodlesData)
    #expect(try Data(contentsOf: files.url(for: kept.photoID)) == jpeg)
    #expect(try manager.prepareRestore(from: result.url, into: journal()).missingPhotoCount == 2)

    addPhoto(second)
    addPhoto(third)
    try context.save()
    let next = try #require(try manager.writeBackup([entry, other], moods: [], to: directory, now: .now.addingTimeInterval(2)))
    #expect(next.missingPhotoCount == 0)
    #expect(try manager.prepareRestore(from: result.url, into: journal()).missingPhotoCount == 0)
  }

  @Test func anOldPhotoStaysWhileAnExtraStillNamesItAndALatePhotoHasThirtyDays() throws {
    let now = Date(timeIntervalSince1970: 1700000000)
    let original = try backUp([], now: now.addingTimeInterval(-1))
    addPhoto(kept)
    let linked = try backUp([traced, kept], now: now)
    let old = files.url(for: kept.photoID)
    let late = files.url(for: UUID())
    let fm = FileManager.default
    try fm.copyItem(at: old, to: late)
    let boundary = now.addingTimeInterval(-30 * 86400)
    try fm.setAttributes([.modificationDate: boundary.addingTimeInterval(-2)], ofItemAtPath: old.path)
    try fm.setAttributes([.modificationDate: boundary], ofItemAtPath: late.path)
    try files.prune(prefix: BackupManager.backupFilePrefix, now: now)
    #expect(fm.fileExists(atPath: old.path))
    #expect(fm.fileExists(atPath: late.path))
    try manager.deleteBackup(at: linked)
    try files.prune(now: now)
    let end = now.addingTimeInterval(30 * 86400)
    try files.prune(prefix: BackupManager.backupFilePrefix, now: end)
    #expect(fm.fileExists(atPath: old.path))
    #expect(fm.fileExists(atPath: late.path))
    try files.prune(prefix: BackupManager.backupFilePrefix, now: end.addingTimeInterval(1))
    #expect(!fm.fileExists(atPath: old.path))
    #expect(!fm.fileExists(atPath: late.path))
    #expect(fm.fileExists(atPath: original.path))
  }

  @Test(arguments: ["broken.json", ".pending.json.icloud"])
  func anUnreadableBackupProtectsPhotosWithoutBlockingTheSevenCopyLimit(name: String) throws {
    addPhoto(kept)
    let old = try backUp([kept])
    try manager.deleteBackup(at: old)
    let file = files.url(for: kept.photoID)
    try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1)], ofItemAtPath: file.path)
    try Data([1]).write(to: directory.appendingPathComponent(name))
    for second in 1...8 { _ = try backUp([], now: Date.now.addingTimeInterval(TimeInterval(second))) }
    #expect(FileManager.default.fileExists(atPath: file.path))
    #expect(try manager.listBackups(in: directory).count == 7)
  }

  @Test func anExtraThatCannotBeReadInAnotherBackupProtectsPhotos() throws {
    addPhoto(kept)
    try manager.deleteBackup(at: try backUp([kept]))
    let entry = DayEntry(body: "note", calendarDate: day)
    entry.extraDoodlesData = Data([7])
    _ = try manager.writeBackup([entry], moods: [], to: directory)
    #expect(throws: CocoaError.self) {
      try files.prune(prefix: BackupManager.backupFilePrefix, now: .now.addingTimeInterval(31 * 86400))
    }
    #expect(FileManager.default.fileExists(atPath: files.url(for: kept.photoID).path))
  }

  @Test func aLinkWithoutAReadableIDStaysInTheBackup() throws {
    let bytes = Data(#"[{"points":[[1,2]],"photo":{"role":"kept","photoID":"new"}}]"#.utf8)
    let data = try manager.serializeEntries([DayEntry(body: "", calendarDate: day, drawingData: bytes)], moods: [])
    #expect(try JSONDecoder().decode([DayEntryDTO].self, from: data).first?.drawingData == bytes)
  }

  private func journal() throws -> ModelContainer {
    let configuration = ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
    return try ModelContainer(for: DayEntry.self, DayMood.self, DoodlePhoto.self, configurations: configuration)
  }

  @Test func restoringKeepsTheIDAndRetiresOnlyPhotosWhoseLastLinkWasReplaced() throws {
    addPhoto(kept)
    let url = try backUp([kept, kept])
    let store = try journal()
    let writer = ModelContext(store)
    let unrelated = UUID()
    writer.insert(DoodlePhoto(photoID: unrelated, imageData: jpeg, createdAt: .now, role: "kept"))
    writer.insert(DoodlePhoto(photoID: traced.photoID, imageData: jpeg, createdAt: .now, role: "traced"))
    writer.insert(DayEntry(body: "old", calendarDate: day, drawingData: try drawing(traced)))
    try writer.save()

    let plan = try manager.prepareRestore(from: url, into: store)
    #expect(plan.missingPhotoCount == 0)
    #expect(throws: CocoaError.self) {
      try manager.restoreBackup(plan, into: store, commit: { _ in throw CocoaError(.fileWriteOutOfSpace) })
    }
    let unchanged = ModelContext(store)
    #expect(try unchanged.fetch(FetchDescriptor<DayEntry>()).map(\.body) == ["old"])
    #expect(try DoodlePhoto.rows(for: kept.photoID, in: unchanged).isEmpty)
    #expect(try DoodlePhoto.rows(for: traced.photoID, in: unchanged).count == 1)

    _ = try manager.restoreBackup(plan, into: store)
    DoodlePhoto.finishDeletions()
    let reader = ModelContext(store)
    let restored = try #require(try reader.fetch(FetchDescriptor<DayEntry>()).first)
    #expect(restored.doodles.compactMap { PhotoLink.read($0.drawingData) } == [kept, kept])
    #expect(try DoodlePhoto.rows(for: kept.photoID, in: reader).map(\.imageData) == [jpeg])
    #expect(try DoodlePhoto.rows(for: traced.photoID, in: reader).isEmpty)
    #expect(try DoodlePhoto.rows(for: unrelated, in: reader).count == 1)
  }

  @Test(arguments: [true, false])
  func missingOrDamagedPhotosNeedConsentAndLeaveOnlyLines(damaged: Bool) throws {
    addPhoto(kept)
    let other = PhotoLink(role: .kept)
    addPhoto(other)
    let url = try backUp([kept, kept, other])
    let file = files.url(for: kept.photoID)
    if damaged { try Data([1, 2]).write(to: file) } else { try FileManager.default.removeItem(at: file) }
    let store = try journal()
    let writer = ModelContext(store)
    writer.insert(DayEntry(body: "old", calendarDate: day))
    try writer.save()
    let plan = try manager.prepareRestore(from: url, into: store)
    #expect(plan.missingPhotoCount == 1)
    #expect(plan.cloudPhotoCount == 0)
    #expect(try ModelContext(store).fetch(FetchDescriptor<DayEntry>()).map(\.body) == ["old"])
    #expect(try ModelContext(store).fetchCount(FetchDescriptor<DoodlePhoto>()) == 0)
    _ = try manager.restoreBackup(plan, into: store)
    let reader = ModelContext(store)
    let result = try #require(try reader.fetch(FetchDescriptor<DayEntry>()).first)
    #expect(result.doodles.map { PhotoLink.read($0.drawingData) } == [nil, nil, other])
    #expect(try reader.fetch(FetchDescriptor<DoodlePhoto>()).map(\.photoID) == [other.photoID.uuidString])
  }

  @Test func aLocalPhotoSurvivesTheRestoreEvenWhenItsFileIsGone() throws {
    addPhoto(kept)
    let url = try backUp([kept])
    try FileManager.default.removeItem(at: files.url(for: kept.photoID))
    let original = try #require(try context.fetch(FetchDescriptor<DoodlePhoto>()).first)
    let plan = try manager.prepareRestore(from: url, into: context.container)
    _ = try manager.restoreBackup(plan, into: context.container)
    DoodlePhoto.finishDeletions()
    let rows = try ModelContext(context.container).fetch(FetchDescriptor<DoodlePhoto>())
    #expect(rows.map(\.persistentModelID) == [original.persistentModelID])
  }

  @Test func aRestoreTakesAPhotoThatIsBeingDeletedFromTheBackup() async throws {
    addPhoto(kept)
    let url = try backUp([kept])
    let store = context.container
    let plan = try manager.prepareRestore(from: url, into: store)
    let deletion = holdDeletion(of: kept, in: store)
    let restore = Task.detached { [manager] in try manager.restoreBackup(plan, into: store) }
    try await Task.sleep(for: .milliseconds(500))
    deletion.signal()
    _ = try await restore.value
    DoodlePhoto.finishDeletions()
    let reader = ModelContext(store)
    let restored = try #require(try reader.fetch(FetchDescriptor<DayEntry>()).first?.drawingData)
    #expect(PhotoLink.read(restored) == kept)
    #expect(try DoodlePhoto.rows(for: kept.photoID, in: reader).map(\.imageData) == [jpeg])
  }

  @Test func aPhotoThatIsBeingDeletedCountsAsMissingWithoutItsFile() async throws {
    addPhoto(kept)
    let url = try backUp([kept])
    try FileManager.default.removeItem(at: files.url(for: kept.photoID))
    let store = context.container
    let deletion = holdDeletion(of: kept, in: store)
    let plan = Task.detached { [manager] in try manager.prepareRestore(from: url, into: store) }
    try await Task.sleep(for: .milliseconds(500))
    deletion.signal()
    #expect(try await plan.value.missingPhotoCount == 1)
  }

  /// Queue the end of a deletion that found no link to the photo and return the signal it waits for.
  private func holdDeletion(of link: PhotoLink, in store: ModelContainer) -> DispatchSemaphore {
    let signal = DispatchSemaphore(value: 0)
    DoodlePhoto.deletionQueue.async {
      signal.wait()
      let writer = ModelContext(store)
      do {
        for row in try DoodlePhoto.rows(for: link.photoID, in: writer) { writer.delete(row) }
        try writer.save()
      } catch {
        Issue.record(error)
      }
    }
    return signal
  }

  @Test(arguments: ["deleted", "evicted"])
  func aPhotoLostAfterConfirmationAbortsBeforeReplacingAnything(reason: String) throws {
    addPhoto(kept)
    let url = try backUp([kept])
    let store = try journal()
    let writer = ModelContext(store)
    writer.insert(DayEntry(body: "old", calendarDate: day))
    try writer.save()
    let plan = try manager.prepareRestore(from: url, into: store)
    let file = files.url(for: kept.photoID)
    if reason == "evicted" {
      let placeholder = file.deletingLastPathComponent().appendingPathComponent(".\(file.lastPathComponent).icloud")
      try FileManager.default.moveItem(at: file, to: placeholder)
    } else {
      try FileManager.default.removeItem(at: file)
    }
    #expect(throws: CocoaError.self) { try manager.restoreBackup(plan, into: store) }
    #expect(try ModelContext(store).fetch(FetchDescriptor<DayEntry>()).map(\.body) == ["old"])
  }

  @Test func aMoodOnlyRestorePreservesBothKindsOfPhotos() throws {
    addPhoto(kept)
    addPhoto(traced, role: "traced")
    _ = try backUp([kept, traced])
    let mood = DayMood(calendarDate: day, moodRawValue: "good", updatedAt: .now)
    let url = try #require(try manager.writeBackup([], moods: [mood], to: directory)).url
    let plan = try manager.prepareRestore(from: url, into: context.container)
    let result = try manager.restoreBackup(plan, into: context.container)
    let reader = ModelContext(context.container)
    #expect(result.hasOnlyMoods)
    #expect(try reader.fetchCount(FetchDescriptor<DoodlePhoto>()) == 2)
    #expect(try reader.fetch(FetchDescriptor<DayEntry>()).first?.doodleCount == 2)
    #expect(try DayMood.current(on: day, in: reader)?.mood == .good)
  }

  @Test func aDamagedKeptRowIsRepairedFromDiskWithTheSameID() throws {
    addPhoto(kept)
    let url = try backUp([kept])
    let target = try journal()
    let writer = ModelContext(target)
    writer.insert(DoodlePhoto(photoID: kept.photoID, imageData: Data([0]), createdAt: .now, role: "kept"))
    try writer.save()
    let plan = try manager.prepareRestore(from: url, into: target)
    _ = try manager.restoreBackup(plan, into: target)
    #expect(try DoodlePhoto.rows(for: kept.photoID, in: ModelContext(target)).map(\.imageData) == [jpeg])
  }

  @Test(arguments: ["traced", "future"])
  func anotherRoleCannotSupplyPixelsWhenTheBackupPhotoIsMissing(reason: String) throws {
    addPhoto(kept)
    let url = try backUp([kept])
    try FileManager.default.removeItem(at: files.url(for: kept.photoID))
    let target = try journal()
    let writer = ModelContext(target)
    writer.insert(DoodlePhoto(photoID: kept.photoID, imageData: jpeg, createdAt: .now, role: reason))
    try writer.save()
    let plan = try manager.prepareRestore(from: url, into: target)
    #expect(plan.missingPhotoCount == 1)
    _ = try manager.restoreBackup(plan, into: target)
    let reader = ModelContext(target)
    #expect(try reader.fetch(FetchDescriptor<DoodlePhoto>()).compactMap(\.role) == [reason])
    let bytes = try #require(try reader.fetch(FetchDescriptor<DayEntry>()).first?.drawingData)
    #expect(PhotoLink.read(bytes) == nil)
    #expect(try JSONDecoder().decode([PathData].self, from: bytes).first?.points == [.zero, CGPoint(x: 14, y: 20)])
  }

  @Test func a215BackupRestoresLinesAndRemovesOnlyDisplacedPhotos() throws {
    addPhoto(kept)
    _ = try backUp([kept])
    let url = directory.appendingPathComponent("old.json")
    let bytes = Data(#"[{"points":[[0,0],[3,4]],"isDot":false}]"#.utf8)
    let json = #"[{"body":"earlier","createdAt":764726400,"drawingData":"\#(bytes.base64EncodedString())"}]"#
    try Data(json.utf8).write(to: url)
    let plan = try manager.prepareRestore(from: url, into: context.container)
    _ = try manager.restoreBackup(plan, into: context.container)
    DoodlePhoto.finishDeletions()
    let reader = ModelContext(context.container)
    #expect(try reader.fetch(FetchDescriptor<DayEntry>()).map(\.drawingData) == [bytes])
    #expect(try reader.fetchCount(FetchDescriptor<DoodlePhoto>()) == 0)
  }

  @Test(arguments: [URLUbiquitousItemDownloadingStatus.current, .notDownloaded, .downloaded])
  func cloudFilesAreDownloadedBeforeReadingWhenNeeded(state: URLUbiquitousItemDownloadingStatus) throws {
    let file = directory.appendingPathComponent("cloud.jpg")
    if state == .current { try jpeg.write(to: file) }
    var downloaded = false
    let data = try BackupPhotoFiles.read(file, status: { _ in downloaded ? .current : state }, download: { url in
      downloaded = true
      try jpeg.write(to: url)
    })
    #expect(downloaded == (state != .current))
    #expect(data == jpeg)
  }

  @Test(arguments: ["damaged", "no line"])
  func oneBadDrawingGoesThroughUnchangedAndTheGoodDaysKeepTheirPhotos(reason: String) throws {
    let other = PhotoLink(role: .kept)
    addPhoto(kept)
    addPhoto(other)
    var empty = PathData(points: [])
    empty.photo = PhotoLink(role: .kept)
    let bad = try reason == "damaged" ? Data(drawing(kept).dropLast()) : JSONEncoder().encode([empty])
    let drawings = ["2026-12-28": try drawing(kept), "2026-12-29": bad, "2026-12-30": try drawing(other)]
    let entries = try drawings.map { DayEntry(body: "", calendarDate: try #require(CalendarDate(dateString: $0)), drawingData: $1) }
    entries.forEach(context.insert)
    try context.save()
    let backup = try #require(try manager.writeBackup(entries, moods: [], to: directory))
    #expect(backup.missingPhotoCount == 0)

    let store = try journal()
    let plan = try manager.prepareRestore(from: backup.url, into: store)
    #expect(plan.missingPhotoCount == 0)
    _ = try manager.restoreBackup(plan, into: store)
    let reader = ModelContext(store)
    let restored = try reader.fetch(FetchDescriptor<DayEntry>()).map { ($0.dateString, $0.drawingData) }
    #expect(Dictionary(uniqueKeysWithValues: restored) == drawings)
    #expect(try Set(reader.fetch(FetchDescriptor<DoodlePhoto>()).map(\.photoID)) == [kept.photoID.uuidString, other.photoID.uuidString])
  }

  @Test func untouchedExtraDoodlesKeepTheirOriginalBytes() throws {
    let entry = DayEntry(body: "", calendarDate: day, drawingData: Data([0]))
    let extra = Doodle(drawingData: try drawing(kept))
    let encoder = JSONEncoder()
    encoder.outputFormatting = .prettyPrinted
    for bytes in [Data(), try encoder.encode([extra])] {
      entry.extraDoodlesData = bytes
      let data = try manager.serializeEntries([entry], moods: [])
      let row = try #require(try JSONDecoder().decode([DayEntryDTO].self, from: data).first)
      #expect(row.drawingData == Data([0]))
      #expect(row.extraDoodlesData == bytes)
    }
  }

  @Test(arguments: ["kept", "future", "traced"])
  func aFutureLinkRetainsItsBytesAndPhotoUnlessExplicitlyTraced(role: String) throws {
    let photo = ["version": 2, "role": role, "photoID": kept.photoID.uuidString, "new": ["tint": 3]] as [String: Any]
    let data = try JSONSerialization.data(withJSONObject: [["points": [[1, 2]], "photo": photo]])
    let entry = DayEntry(body: "newer", calendarDate: day, drawingData: data)
    context.insert(entry)
    addPhoto(kept)
    try context.save()
    let result = try #require(try manager.writeBackup([entry], moods: [], to: directory))
    let plan = try manager.prepareRestore(from: result.url, into: context.container)
    #expect(plan.missingPhotoCount == 0)
    _ = try manager.restoreBackup(plan, into: context.container)
    DoodlePhoto.finishDeletions()
    let reader = ModelContext(context.container)
    let bytes = try #require(try reader.fetch(FetchDescriptor<DayEntry>()).first?.drawingData)
    if role == "traced" {
      #expect(!FileManager.default.fileExists(atPath: files.url(for: kept.photoID).path))
      #expect(try DoodlePhoto.Reference.read(bytes) == nil)
    } else {
      #expect(bytes == data)
      #expect(try Data(contentsOf: files.url(for: kept.photoID)) == jpeg)
      #expect(try DoodlePhoto.rows(for: kept.photoID, in: reader).count == 1)
    }
  }

  @Test func onlyRestoreChecksTheContentsOfAnExistingPhoto() throws {
    addPhoto(kept)
    let url = try backUp([kept])
    let file = files.url(for: kept.photoID)
    let shortened = jpeg.dropLast(2)
    try shortened.write(to: file)
    let next = try backUp([kept], now: .now.addingTimeInterval(1))
    #expect(try Data(contentsOf: file) == shortened)
    for backup in [url, next] {
      #expect(try manager.prepareRestore(from: backup, into: journal()).missingPhotoCount == 1)
    }
    try Data().write(to: file)
    _ = try backUp([kept], now: .now.addingTimeInterval(2))
    #expect(try Data(contentsOf: file) == jpeg)
  }

  @Test func aBackupLeavesEvictedPhotosAloneEvenWithLocalPixels() throws {
    addPhoto(kept)
    _ = try backUp([kept])
    let file = files.url(for: kept.photoID)
    try Data().write(to: file)
    for state in [URLUbiquitousItemDownloadingStatus.notDownloaded, .downloaded] {
      #expect(try files.write([kept.photoID], from: context.container, status: { _ in state }) == 0)
      #expect(try Data(contentsOf: file).isEmpty)
    }
    #expect(try files.write([kept.photoID], from: context.container, status: { _ in .current }) == 0)
    #expect(try Data(contentsOf: file) == jpeg)
    let placeholder = file.deletingLastPathComponent().appendingPathComponent(".\(file.lastPathComponent).icloud")
    try FileManager.default.moveItem(at: file, to: placeholder)
    #expect(try files.write([kept.photoID], from: context.container) == 0)
    #expect(!FileManager.default.fileExists(atPath: file.path))
  }

  @Test func reusingAnOldFileProtectsItIfThePriorBackupExpiresBeforeTheNewOneArrives() throws {
    addPhoto(kept)
    let now = Date(timeIntervalSince1970: 1700000000)
    let url = try backUp([kept], now: now)
    let file = files.url(for: kept.photoID)
    let old = now.addingTimeInterval(-15 * 86400)
    try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: file.path)
    try files.write([kept.photoID], from: nil, now: now.addingTimeInterval(-1))
    let before = try FileManager.default.attributesOfItem(atPath: file.path)
    #expect(before[.modificationDate] as? Date == old)
    try files.write([kept.photoID], from: nil, now: now)
    let attributes = try FileManager.default.attributesOfItem(atPath: file.path)
    #expect(attributes[.modificationDate] as? Date == now)
    try manager.deleteBackup(at: url)
    try files.prune(prefix: BackupManager.backupFilePrefix, now: now.addingTimeInterval(30 * 86400))
    #expect(try Data(contentsOf: file) == jpeg)
  }

  @Test func anEvictedPhotoGetsThirtyDaysFromTheFirstScanWithoutItsBackup() throws {
    addPhoto(kept)
    let url = try backUp([kept])
    let file = files.url(for: kept.photoID)
    let now = Date.now.addingTimeInterval(31 * 86400)
    let prefix = BackupManager.backupFilePrefix
    let arriving = try Data(contentsOf: url)
    try FileManager.default.removeItem(at: url)
    #expect(try files.write([kept.photoID], from: context.container, now: now, status: { _ in .notDownloaded }) == 0)
    try files.prune(prefix: prefix, now: now)
    #expect(try Data(contentsOf: file) == jpeg)
    try arriving.write(to: url)
    try files.prune(prefix: prefix, now: now.addingTimeInterval(86400))
    try FileManager.default.removeItem(at: url)
    try files.prune(prefix: prefix, now: now.addingTimeInterval(32 * 86400))
    #expect(try Data(contentsOf: file) == jpeg)
    try files.prune(prefix: prefix, now: now.addingTimeInterval(63 * 86400))
    #expect(!FileManager.default.fileExists(atPath: file.path))
    _ = try backUp([kept], now: now.addingTimeInterval(64 * 86400))
    #expect(try Data(contentsOf: file) == jpeg)
  }

  @Test func anUndownloadedOrOutdatedBackupStopsPruning() throws {
    addPhoto(kept)
    let url = try backUp([kept])
    try manager.deleteBackup(at: url)
    try files.prune(now: .now)
    _ = try backUp([])
    let file = files.url(for: kept.photoID)
    let now = Date.now.addingTimeInterval(32 * 86400)
    for state in [URLUbiquitousItemDownloadingStatus.downloaded, .notDownloaded] {
      #expect(throws: CocoaError.self) {
        try files.prune(prefix: BackupManager.backupFilePrefix, now: now, status: { _ in state })
      }
      #expect(FileManager.default.fileExists(atPath: file.path))
    }
    try files.prune(prefix: BackupManager.backupFilePrefix, now: now, status: { _ in .current })
    #expect(FileManager.default.fileExists(atPath: file.path))
    try files.prune(prefix: BackupManager.backupFilePrefix, now: now.addingTimeInterval(31 * 86400))
    #expect(!FileManager.default.fileExists(atPath: file.path))
  }

  @Test func anUnavailableNewVersionCannotBeReplacedByTheOlderDownload() throws {
    let file = directory.appendingPathComponent("old.jpg")
    try jpeg.write(to: file)
    #expect(throws: CocoaError.self) {
      try BackupPhotoFiles.read(file, status: { _ in .downloaded }, download: { _ in })
    }
  }

  @Test func readingWaitsForTheCoordinatedDownloadToFinish() throws {
    let file = directory.appendingPathComponent("late.jpg")
    try Data([0]).write(to: file)
    let pixels = jpeg
    let started = DispatchSemaphore(value: 0)
    let finish = DispatchSemaphore(value: 0)
    let queue = DispatchQueue.global(qos: .utility)
    queue.async {
      var error: NSError?
      NSFileCoordinator().coordinate(writingItemAt: file, options: [], error: &error) { url in
        started.signal()
        if finish.wait(timeout: .now() + 5) == .success { try? pixels.write(to: url) }
      }
    }
    try #require(started.wait(timeout: .now() + 5) == .success)
    let bytes = try BackupPhotoFiles.read(file, status: { url in
      try Data(contentsOf: url) == pixels ? .current : .notDownloaded
    }, download: { _ in
      queue.asyncAfter(deadline: .now() + .milliseconds(100)) { finish.signal() }
    })
    #expect(bytes == jpeg)
  }

  @Test func pruningRemovesOnlyUnreferencedRegularPhotoFilesAfterTheLastBackupExpires() throws {
    addPhoto(kept)
    let now = Date(timeIntervalSince1970: 1700000000)
    let url = try backUp([kept], now: now)
    let file = files.url(for: kept.photoID)
    let folder = file.deletingLastPathComponent()
    let other = folder.appendingPathComponent(UUID().uuidString + ".txt")
    let subfolder = files.url(for: UUID())
    let lower = folder.appendingPathComponent("00112233-aabb-ccdd-eeff-001122334455.jpg")
    let fm = FileManager.default
    try fm.createDirectory(at: subfolder, withIntermediateDirectories: true)
    try Data([1]).write(to: other)
    try jpeg.write(to: lower)
    for path in [file, url, other, subfolder, lower] {
      try fm.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1)], ofItemAtPath: path.path)
    }
    for i in 1...7 { _ = try backUp([], now: now.addingTimeInterval(TimeInterval(i))) }
    #expect(try manager.listBackups(in: directory).count == 7)
    #expect(!fm.fileExists(atPath: url.path))
    try files.prune(prefix: BackupManager.backupFilePrefix, now: now.addingTimeInterval(31 * 86400))
    #expect(!fm.fileExists(atPath: file.path))
    #expect(fm.fileExists(atPath: other.path))
    #expect(fm.fileExists(atPath: subfolder.path))
    #expect(try Data(contentsOf: lower) == jpeg)
  }

  @Test func aBackupThatArrivesDuringCleanupProtectsItsPhoto() throws {
    addPhoto(kept)
    let original = try backUp([kept])
    let arriving = try Data(contentsOf: original)
    try manager.deleteBackup(at: original)
    try files.prune(now: .now)
    _ = try backUp([], now: .now.addingTimeInterval(1))
    let late = directory.appendingPathComponent("late.json")
    #expect(throws: CocoaError.self) {
      try files.prune(prefix: BackupManager.backupFilePrefix, now: .now.addingTimeInterval(31 * 86400)) { _ in
        try arriving.write(to: late)
        return .current
      }
    }
    #expect(try Data(contentsOf: files.url(for: kept.photoID)) == jpeg)
    #expect(try manager.prepareRestore(from: late, into: journal()).missingPhotoCount == 0)
  }

  @Test(arguments: ["traced", "future"])
  func aValidBackupFileRestoresTheKeptRoleWithoutChangingOtherRows(role: String) throws {
    addPhoto(kept)
    let url = try backUp([kept])
    let target = try journal()
    let writer = ModelContext(target)
    let other = DoodlePhoto(photoID: kept.photoID, imageData: Data([1]), createdAt: .now, role: role)
    writer.insert(other)
    try writer.save()
    let plan = try manager.prepareRestore(from: url, into: target)
    _ = try manager.restoreBackup(plan, into: target)
    let reader = ModelContext(target)
    let rows = try DoodlePhoto.rows(for: kept.photoID, in: reader)
    #expect(rows.count == 2)
    #expect(rows.first { $0.role == role }?.persistentModelID == other.persistentModelID)
    let bytes = try #require(try reader.fetch(FetchDescriptor<DayEntry>()).first?.drawingData)
    #expect(try DoodlePhoto.resolve(bytes, in: reader)?.imageData == jpeg)
  }

  @Test func multipleRowsWithOneIDUseTheAvailableKeptImageWithoutInsertingAnotherCopy() throws {
    let fixture = DoodlePhotoTests()
    let trace = try DoodlePhotoJPEG(square: fixture.square(24)).data
    addPhoto(kept, role: "traced", data: trace)
    addPhoto(kept, data: Data([0]))
    addPhoto(kept)
    addPhoto(kept)
    let url = try backUp([kept])
    let file = files.url(for: kept.photoID)
    #expect(try Data(contentsOf: file) == jpeg)
    try FileManager.default.removeItem(at: file)
    let duplicates = try DoodlePhoto.rows(for: kept.photoID, in: context)
    let ids = duplicates.map(\.persistentModelID)
    let other = DoodlePhoto(photoID: kept.photoID, imageData: trace, createdAt: .now, role: "kept")
    let corrupt = try #require(duplicates.first { $0.imageData == Data([0]) })
    let wrongRole = try #require(duplicates.first { $0.role == "traced" })
    #expect(DoodlePhoto.image(in: [corrupt, wrongRole] + duplicates + [other], role: .kept)?.data == jpeg)
    for _ in 0..<2 {
      let plan = try manager.prepareRestore(from: url, into: context.container)
      _ = try manager.restoreBackup(plan, into: context.container)
    }
    DoodlePhoto.finishDeletions()
    let reader = ModelContext(context.container)
    let rows = try DoodlePhoto.rows(for: kept.photoID, in: reader)
    #expect(Set(rows.map(\.persistentModelID)) == Set(ids))
    let bytes = try #require(try reader.fetch(FetchDescriptor<DayEntry>()).first?.drawingData)
    #expect(try DoodlePhoto.resolve(bytes, in: reader)?.imageData == jpeg)
  }

  @Test func anOverlappingRestoreIsRefusedUntilTheFirstOneEnds() throws {
    let url = try backUp([traced])
    let store = try journal()
    let plan = try manager.prepareRestore(from: url, into: store)
    _ = try manager.restoreBackup(plan, into: store, commit: { writer in
      #expect(throws: CocoaError.self) { try manager.restoreBackup(plan, into: store) }
      try writer.save()
    })
    _ = try manager.restoreBackup(plan, into: store)
    #expect(try ModelContext(store).fetchCount(FetchDescriptor<DayEntry>()) == 1)
  }

  @Test func cancellationCannotPublishOrCommitEvenWithoutPhotos() async throws {
    let url = try backUp([])
    let store = try journal()
    let plan = try manager.prepareRestore(from: url, into: store)
    let manager = self.manager
    let directory = self.directory
    await Task {
      withUnsafeCurrentTask { $0?.cancel() }
      #expect(throws: CancellationError.self) {
        try manager.writeBackup([], moods: [], to: directory)
      }
      #expect(throws: CancellationError.self) { try manager.restoreBackup(plan, into: store) }
      #expect(throws: CancellationError.self) { try manager.deleteBackup(at: url) }
    }.value
    #expect(try manager.listBackups(in: directory).count == 1)
    #expect(try ModelContext(store).fetchCount(FetchDescriptor<DayEntry>()) == 0)
  }

  @Test func aRestoreWithSpaceForOnlyOnePhotoLeavesTheJournalUntouched() throws {
    let second = PhotoLink(role: .kept)
    addPhoto(kept)
    addPhoto(second)
    let url = try backUp([kept, second])
    let config = ModelConfiguration(url: directory.appendingPathComponent("Journal.store"), cloudKitDatabase: .none)
    let target = try ModelContainer(for: DayEntry.self, DayMood.self, DoodlePhoto.self, configurations: config)
    let writer = ModelContext(target)
    writer.insert(DayEntry(body: "old", calendarDate: day))
    try writer.save()
    let plan = try manager.prepareRestore(from: url, into: target)
    let available = try 2 * (Data(contentsOf: url).count + jpeg.count) + 1_048_576
    var attempts = 0
    #expect(throws: CocoaError.self) {
      try manager.restoreBackup(plan, into: target, freeSpace: { _ in
        attempts += 1
        return available
      })
    }
    #expect(attempts == 3)
    let reader = ModelContext(target)
    #expect(try reader.fetch(FetchDescriptor<DayEntry>()).map(\.body) == ["old"])
    #expect(try reader.fetchCount(FetchDescriptor<DoodlePhoto>()) == 0)
    _ = try manager.restoreBackup(plan, into: target)
    #expect(try ModelContext(target).fetchCount(FetchDescriptor<DoodlePhoto>()) == 2)
  }

  @Test func canceledPhotoOperationsStopBeforeReadingOrStagingPixels() async throws {
    addPhoto(kept)
    let url = try backUp([kept])
    let store = try journal()
    let plan = try manager.prepareRestore(from: url, into: store)
    let files = self.files
    let manager = self.manager
    let id = kept.photoID
    try FileManager.default.removeItem(at: files.url(for: id))
    await Task {
      #expect(throws: CancellationError.self) {
        try files.requestDownloads(for: [id], in: store, status: { _ in
          withUnsafeCurrentTask { $0?.cancel() }
          return .notDownloaded
        }, download: { _ in Issue.record("Requested after cancellation") })
      }
      #expect(throws: CancellationError.self) { try files.write([id], from: nil) }
      #expect(throws: CancellationError.self) {
        try files.requestDownloads(for: [id], in: store, status: { _ in Issue.record("Read after cancellation"); return nil })
      }
      #expect(throws: CancellationError.self) { try manager.prepareRestore(from: url, into: store) }
      #expect(throws: CancellationError.self) { try manager.restoreBackup(plan, into: store) }
    }.value
    #expect(try ModelContext(store).fetchCount(FetchDescriptor<DayEntry>()) == 0)
  }

  @Test func aLocalPhotoLostWhileStagingAnotherPhotoAbortsTheRestore() throws {
    let other = PhotoLink(role: .kept)
    addPhoto(kept)
    addPhoto(other)
    let url = try backUp([kept, other])
    let config = ModelConfiguration(url: directory.appendingPathComponent("Journal.store"), cloudKitDatabase: .none)
    let target = try ModelContainer(for: DayEntry.self, DayMood.self, DoodlePhoto.self, configurations: config)
    let writer = ModelContext(target)
    writer.insert(DayEntry(body: "original", calendarDate: day))
    try writer.save()
    let plan = try manager.prepareRestore(from: url, into: target)
    for local in [kept, other] {
      let file = files.url(for: local.photoID)
      try FileManager.default.removeItem(at: file)
      let row = DoodlePhoto(photoID: local.photoID, imageData: jpeg, createdAt: .now, role: "kept")
      writer.insert(row)
      try writer.save()
      var checkedRows = false
      #expect(throws: CocoaError.self) {
        try manager.restoreBackup(plan, into: target, freeSpace: { _ in
          if checkedRows {
            writer.delete(row)
            try writer.save()
          }
          checkedRows = true
          return 10_000_000
        })
      }
      let reader = ModelContext(target)
      #expect(try reader.fetchCount(FetchDescriptor<DoodlePhoto>()) == 0)
      #expect(try reader.fetch(FetchDescriptor<DayEntry>()).map(\.body) == ["original"])
      try jpeg.write(to: file)
    }
  }

  @Test func onlyUnclaimedPhotosNeedOtherBackupContents() throws {
    let now = Date.now
    let prefix = BackupManager.backupFilePrefix
    let file = files.url(for: kept.photoID)
    let other = directory.appendingPathComponent("unavailable.json")
    try Data([1]).write(to: other)
    var reads = 0
    func check(_ url: URL) -> URLUbiquitousItemDownloadingStatus {
      reads += 1
      return .notDownloaded
    }
    try files.prune(prefix: prefix, now: now, status: check)
    addPhoto(kept)
    _ = try backUp([kept])
    try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 10)], ofItemAtPath: file.path)
    try files.prune(prefix: prefix, now: now, keeping: [kept.photoID], status: check)
    #expect(reads == 0)
    #expect(throws: CocoaError.self) { try files.prune(prefix: prefix, now: now, status: check) }
    #expect(reads == 1)
    #expect(try Data(contentsOf: file) == jpeg)
  }

  @Test func aRestoreWithoutPhotosAlsoNeedsSpaceForTheRows() throws {
    let url = try backUp([traced])
    let config = ModelConfiguration(url: directory.appendingPathComponent("Journal.store"), cloudKitDatabase: .none)
    let target = try ModelContainer(for: DayEntry.self, DayMood.self, DoodlePhoto.self, configurations: config)
    let plan = try manager.prepareRestore(from: url, into: target)
    let minimum = try 2 * Data(contentsOf: url).count + 1_048_576
    #expect(throws: CocoaError.self) {
      try manager.restoreBackup(plan, into: target, freeSpace: { _ in minimum - 1 })
    }
    #expect(try ModelContext(target).fetchCount(FetchDescriptor<DayEntry>()) == 0)
    let result = try manager.restoreBackup(plan, into: target, freeSpace: { _ in minimum })
    #expect(result.entryCount == 1)
  }

  @Test func preparationRequestsAllCloudPhotosBeforeReadingTheFirst() throws {
    let second = PhotoLink(role: .kept)
    for photo in [kept, second] { addPhoto(photo) }
    let url = try backUp([kept, second])
    var requests = [URL]()
    let plan = try manager.prepareRestore(from: url, into: journal(), photoStatus: { file in
      guard requests.contains(file) else { return .notDownloaded }
      #expect(requests.count == 2)
      return .current
    }, download: { requests.append($0) })
    #expect(Set(requests) == [files.url(for: kept.photoID), files.url(for: second.photoID)])
    #expect(plan.cloudPhotoCount == 0 && plan.missingPhotoCount == 0)
  }

  @Test func preparationSkipsLocalAndCurrentPhotos() throws {
    let second = PhotoLink(role: .kept)
    addPhoto(kept)
    let url = try backUp([kept, second])
    try jpeg.write(to: files.url(for: second.photoID))
    let plan = try manager.prepareRestore(from: url, into: context.container, photoStatus: { file in
      file == self.files.url(for: self.kept.photoID) ? .notDownloaded : .current
    }, download: { _ in Issue.record("Requested an available photo") })
    #expect(plan.cloudPhotoCount == 0 && plan.missingPhotoCount == 0)
  }

  @Test func aFailedCloudDownloadCanBeRetriedOrRestoredAsLines() throws {
    let missing = PhotoLink(role: .kept)
    addPhoto(kept)
    let url = try backUp([kept, kept, missing])
    let store = try journal()
    let file = files.url(for: kept.photoID)
    var attempts = 0
    let plan = try manager.prepareRestore(from: url, into: store, photoStatus: { $0 == file ? .notDownloaded : nil },
      download: { _ in
        attempts += 1
        throw URLError(.notConnectedToInternet)
      })
    #expect(attempts == 1)
    #expect(plan.cloudPhotoCount == 1)
    #expect(plan.missingPhotoCount == 1)
    #expect(try ModelContext(store).fetchCount(FetchDescriptor<DayEntry>()) == 0)

    let retry = try manager.prepareRestore(from: url, into: store)
    #expect(retry.cloudPhotoCount == 0)
    #expect(retry.missingPhotoCount == 1)
    _ = try manager.restoreBackup(plan, into: store)
    let entry = try #require(try ModelContext(store).fetch(FetchDescriptor<DayEntry>()).first)
    #expect(entry.doodles.count == 3)
    #expect(entry.doodles.allSatisfy { PhotoLink.read($0.drawingData) == nil })
    _ = try manager.restoreBackup(retry, into: store)
    #expect(try ModelContext(store).fetchCount(FetchDescriptor<DoodlePhoto>()) == 1)
  }

  @Test func downloadedCorruptionIsMissingButAnEvictedPlaceholderIsInCloud() throws {
    let url = try backUp([kept])
    let file = files.url(for: kept.photoID)
    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data([1]).write(to: file)
    let corrupt = try manager.prepareRestore(from: url, into: journal(), photoStatus: { _ in .current })
    #expect(corrupt.cloudPhotoCount == 0)
    #expect(corrupt.missingPhotoCount == 1)
    let placeholder = file.deletingLastPathComponent().appendingPathComponent(".\(file.lastPathComponent).icloud")
    try FileManager.default.moveItem(at: file, to: placeholder)
    var requests: [URL] = []
    for _ in 1...2 {
      let evicted = try manager.prepareRestore(from: url, into: journal(), photoStatus: { _ in nil },
                                               download: { requests.append($0) })
      #expect(evicted.cloudPhotoCount == 1)
      #expect(evicted.missingPhotoCount == 0)
    }
    #expect(requests == [file, file])
    try jpeg.write(to: file)
    let ready = try manager.prepareRestore(from: url, into: journal(), photoStatus: { _ in .current })
    #expect(ready.cloudPhotoCount == 0 && ready.missingPhotoCount == 0)
  }

  @Test(arguments: [(2049, 12), (12, 2049), (2048, 2048)])
  func aBackupPhotoMustFitTheCanvasLimit(size: (Int, Int)) throws {
    let url = try backUp([kept])
    let file = files.url(for: kept.photoID)
    try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
    let image = try DoodlePhotoTests().square(size.0, height: size.1)
    let destination = try #require(CGImageDestinationCreateWithURL(file as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(destination, image, nil)
    try #require(CGImageDestinationFinalize(destination))
    let plan = try manager.prepareRestore(from: url, into: journal())
    #expect(plan.missingPhotoCount == (max(size.0, size.1) > 2048 ? 1 : 0))
  }

  @Test func anotherStartDuringBackupReturnsWithoutReadingEntriesOrWritingACopy() throws {
    func unreadable() throws -> [DayEntry] { throw CocoaError(.featureUnsupported) }
    let outer = try manager.withBackup(in: directory) {
      for _ in 0..<2 {
        let result = try manager.writeBackup(unreadable(), moods: [], to: directory)
        #expect(result == nil)
      }
      return try manager.listBackups(in: directory).count
    }
    #expect(outer == 0)
    _ = try backUp([])
    #expect(try manager.listBackups(in: directory).count == 1)
  }

  @Test func aManualBackupWaitsForTheRunningOneAndHoldsTheNewestEntries() async throws {
    let store = try journal()
    let writer = ModelContext(store)
    writer.insert(DayEntry(body: "before", calendarDate: day))
    try writer.save()
    var manual: Task<BackupManager.WriteResult, Error>?
    try manager.withBackup(in: directory) {
      manual = Task.detached { [manager, directory] in try await manager.writeNextBackup(of: store, to: directory) }
      Thread.sleep(forTimeInterval: 0.3)
      #expect(try manager.listBackups(in: directory).isEmpty)
      writer.insert(DayEntry(body: "during", calendarDate: .from(day.displayDate.addingTimeInterval(86400))))
      try writer.save()
    }
    let backup = try await #require(manual).value
    let rows = try JSONDecoder().decode([DayEntryDTO].self, from: Data(contentsOf: backup.url))
    #expect(Set(rows.map(\.body)) == ["before", "during"])
    #expect(backup.entryCount == 2)
  }

  @Test func aCanceledCleanupKeepsEveryCopyAndStopsReading() async throws {
    let prefix = BackupManager.backupFilePrefix
    for n in 1...8 { try Data("[]".utf8).write(to: directory.appendingPathComponent("\(prefix)\(n).json")) }
    let files = self.files
    await Task {
      withUnsafeCurrentTask { $0?.cancel() }
      #expect(throws: CancellationError.self) { try files.prune(prefix: prefix, now: .now) }
    }.value
    #expect(try manager.listBackups(in: directory).count == 8)
    addPhoto(kept)
    try manager.deleteBackup(at: backUp([kept]))
    try files.prune(now: .now)
    await Task {
      var reads = 0
      #expect(throws: CancellationError.self) {
        try files.prune(now: .now.addingTimeInterval(31 * 86400)) { _ in
          reads += 1
          withUnsafeCurrentTask { $0?.cancel() }
          return .current
        }
      }
      #expect(reads == 1)
    }.value
    #expect(try Data(contentsOf: files.url(for: kept.photoID)) == jpeg)
  }

  @Test func aPhotoRenewedDuringTheScanIsKept() throws {
    addPhoto(kept)
    try manager.deleteBackup(at: backUp([kept]))
    try files.prune(now: .now)
    _ = try backUp([])
    let file = files.url(for: kept.photoID)
    let now = Date.now.addingTimeInterval(31 * 86400)
    try files.prune(now: now) { _ in
      try FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: file.path)
      return .current
    }
    #expect(try Data(contentsOf: file) == jpeg)
  }

  @Test @MainActor func interactiveWorkResumesAfterDenialAndExpirationEvenIfAlreadyActive() async throws {
    let expire = OSAllocatedUnfairLock<(@MainActor @Sendable () -> Void)?>(initialState: nil)
    let starts = OSAllocatedUnfairLock(initialState: 0)
    var checks = 0
    let attempts = OSAllocatedUnfairLock(initialState: 0)
    let result = try await BackupManager.runInteractive("Test", backgroundTime: { expired in
      if attempts.withLock({ $0 += 1; return $0 }) == 1 { return nil }
      expire.withLock { $0 = expired }
      return {}
    }, isActive: {
      checks += 1
      return checks > 1
    }) {
      let start = starts.withLock { $0 += 1; return $0 }
      if start == 1 {
        await MainActor.run { expire.withLock { $0 }?() }
        throw CocoaError(.userCancelled)
      }
      return start
    }
    #expect(result == 2 && attempts.withLock { $0 } == 3)
    #expect(checks == 3)
  }

  @Test func ordinaryFailureDoesNotBecomeACancellation() async {
    await #expect(throws: CocoaError.self) {
      try await BackupManager.withBackgroundTime("Test", backgroundTime: { _ in {} }) { throw CocoaError(.fileReadUnknown) }
    }
  }

  @Test func deniedBackgroundTimeNeverStartsWork() async {
    await #expect(throws: CancellationError.self) {
      try await BackupManager.withBackgroundTime("Test", backgroundTime: { _ in nil }) {
        Issue.record("Started without background time")
      }
    }
  }

  @Test func expirationWhileStagingAPhotoLeavesTheJournalAndEndsTimeOnce() async throws {
    addPhoto(kept)
    let url = try backUp([kept])
    let config = ModelConfiguration(url: directory.appendingPathComponent("Journal.store"), cloudKitDatabase: .none)
    let target = try ModelContainer(for: DayEntry.self, DayMood.self, DoodlePhoto.self, configurations: config)
    let writer = ModelContext(target)
    writer.insert(DayEntry(body: "old", calendarDate: day))
    try writer.save()
    let plan = try manager.prepareRestore(from: url, into: target)
    let expire = OSAllocatedUnfairLock<(@MainActor @Sendable () -> Void)?>(initialState: nil)
    let ends = OSAllocatedUnfairLock(initialState: 0)
    await #expect(throws: CancellationError.self) {
      try await BackupManager.withBackgroundTime("Test", backgroundTime: { expired in
        expire.withLock { $0 = expired }
        return { ends.withLock { $0 += 1 } }
      }) {
        var calls = 0
        return try BackupManager.shared.restoreBackup(plan, into: target, freeSpace: { _ in
          calls += 1
          if calls == 2 {
            #expect(ends.withLock { $0 } == 0)
            DispatchQueue.main.sync { MainActor.assumeIsolated { expire.withLock { $0 }?() } }
          }
          return Int.max
        })
      }
    }
    #expect(ends.withLock { $0 } == 1)
    let reader = ModelContext(target)
    #expect(try reader.fetch(FetchDescriptor<DayEntry>()).map(\.body) == ["old"])
    #expect(try reader.fetchCount(FetchDescriptor<DoodlePhoto>()) == 0)
  }

  @Test func theDailyCheckRemovesPhotosWithoutCreatingABackupWhenAutomaticBackupIsOff() async throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(false, forKey: BackupScheduler.autoBackupEnabledKey)
    addPhoto(kept)
    try manager.deleteBackup(at: backUp([kept]))
    try files.prune(now: .now)
    let photo = files.url(for: kept.photoID)
    let later = Date.now.addingTimeInterval(31 * 86400)
    defaults.set(later.timeIntervalSince1970, forKey: BackupScheduler.lastAutoBackupAtKey)
    var checks = 0
    for offset in [0, 86399, 86400] {
      try await BackupScheduler.shared.runDailyCheck(defaults: defaults, now: later.addingTimeInterval(Double(offset)),
        directory: { create in
          #expect(!create)
          checks += 1
          return self.directory
        }, backup: { _ in Issue.record("Created a backup"); return true })
    }
    #expect(checks == 2)
    #expect(!FileManager.default.fileExists(atPath: photo.path))
    #expect(try manager.listBackups(in: directory).isEmpty)
    #expect(defaults.double(forKey: BackupScheduler.lastAutoBackupAtKey) == later.timeIntervalSince1970)
  }

  @Test func aBusyWriterLeavesTheAutomaticBackupDue() async throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(1.0, forKey: BackupScheduler.lastAutoBackupAtKey)
    var attempts = 0
    for _ in 1...3 {
      try await BackupScheduler.shared.runDailyCheck(defaults: defaults, now: Date(timeIntervalSince1970: 86401), directory: { create in
        #expect(create)
        return self.directory
      }, backup: { _ in
        attempts += 1
        return attempts == 2
      })
    }
    #expect(attempts == 2)
    #expect(defaults.double(forKey: BackupScheduler.lastAutoBackupAtKey) == 86401)
  }

  @Test func restoreRefusesAFileReplacedByALink() throws {
    let fm = FileManager.default
    let now = Date.now
    let url = try backUp([], now: now)
    let other = directory.appendingPathComponent("personal")
    try fm.moveItem(at: url, to: other)
    try fm.createSymbolicLink(at: url, withDestinationURL: other)
    #expect(throws: CocoaError.self) { try manager.prepareRestore(from: url, into: journal()) }
    #expect(try fm.destinationOfSymbolicLink(atPath: url.path) == other.path)
  }

  @Test func aLinkCannotStandInForAPhoto() throws {
    let fm = FileManager.default
    addPhoto(kept)
    let url = try backUp([kept])
    let file = files.url(for: kept.photoID)
    let other = directory.appendingPathComponent("personal")
    try fm.moveItem(at: file, to: other)
    try fm.createSymbolicLink(at: file, withDestinationURL: other)
    #expect(try manager.prepareRestore(from: url, into: journal()).missingPhotoCount == 1)
    #expect(try fm.destinationOfSymbolicLink(atPath: file.path) == other.path)
  }

  @Test func aLinkedBackupDirectoryIsNeverScanned() throws {
    let link = directory.appendingPathComponent("JoodleBackups")
    let url = try backUp([])
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: directory)
    #expect(throws: CocoaError.self) { try manager.deleteBackup(at: link.appendingPathComponent(url.lastPathComponent)) }
    #expect(FileManager.default.fileExists(atPath: url.path))
    #expect(throws: CocoaError.self) { try manager.listBackups(in: link) }
    #expect(throws: CocoaError.self) { try manager.cleanPhotos(in: link, now: .now) }
    #expect(throws: CocoaError.self) { try manager.writeBackup([], moods: [], to: link) }
  }

  @Test func deletionReturnsBeforePhotoCleanupStarts() throws {
    addPhoto(kept)
    let url = try backUp([kept])
    try manager.deleteBackup(at: url)
    #expect(try manager.listBackups(in: directory).isEmpty)
    try files.prune(now: .now.addingTimeInterval(31 * 86400))
    #expect(try Data(contentsOf: files.url(for: kept.photoID)) == jpeg)
  }

  @Test func aFailedRemovalDoesNotReportTheBackupAsDeleted() throws {
    let url = try backUp([])
    let fm = FileManager.default
    try fm.setAttributes([.posixPermissions: 0o555], ofItemAtPath: directory.path)
    defer { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: directory.path) }
    #expect(throws: CocoaError.self) { try manager.deleteBackup(at: url) }
    #expect(fm.fileExists(atPath: url.path))
  }

  @Test func cleanupAloneSkipsJournalRetentionAndIgnoresFoldersNamedLikeBackups() throws {
    addPhoto(kept)
    try manager.deleteBackup(at: backUp([kept]))
    try files.prune(now: .now)
    let prefix = BackupManager.backupFilePrefix
    for name in [prefix + "9.json", "Notes.icloud"] {
      try FileManager.default.createDirectory(at: directory.appendingPathComponent(name), withIntermediateDirectories: false)
    }
    for n in 1...8 { try Data("[]".utf8).write(to: directory.appendingPathComponent("\(prefix)\(n).json")) }
    try files.prune(now: .now.addingTimeInterval(31 * 86400))
    #expect(try manager.listBackups(in: directory).count == 8)
    #expect(!FileManager.default.fileExists(atPath: files.url(for: kept.photoID).path))
  }

  @Test func aNewerPhotoRestartsTheGracePeriodBeforeItsBackupArrives() throws {
    addPhoto(kept)
    try manager.deleteBackup(at: backUp([kept]))
    try files.prune(now: .now)
    let file = files.url(for: kept.photoID)
    let later = Date.now.addingTimeInterval(31 * 86400)
    try FileManager.default.setAttributes([.modificationDate: later], ofItemAtPath: file.path)
    try files.prune(now: later)
    #expect(try Data(contentsOf: file) == jpeg)
  }

  @Test(arguments: [false, true])
  func aBackupThatChangesDuringCleanupProtectsThePhotoEvenWithTheSameDate(replaced: Bool) throws {
    addPhoto(kept)
    try manager.deleteBackup(at: backUp([kept]))
    try files.prune(now: .now)
    let url = try backUp([])
    let date = Date(timeIntervalSince1970: 1_700_000_000)
    try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
    var reads = 0
    #expect(throws: CocoaError.self) {
      try files.prune(now: .now.addingTimeInterval(31 * 86400)) { _ in
        reads += 1
        if replaced, reads == 1 {
          try Data("[]".utf8).write(to: url, options: .atomic)
          try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        }
        return !replaced && reads == 2 ? .downloaded : .current
      }
    }
    #expect(reads == 2)
    #expect(try Data(contentsOf: files.url(for: kept.photoID)) == jpeg)
  }

  @Test func aMissingFolderRestartsTheGracePeriodWhenThePhotoReturns() throws {
    addPhoto(kept)
    try manager.deleteBackup(at: backUp([kept]))
    try files.prune(now: .now)
    let photo = files.url(for: kept.photoID)
    let folder = photo.deletingLastPathComponent()
    let away = directory.appendingPathComponent("away")
    try FileManager.default.moveItem(at: folder, to: away)
    let later = Date.now.addingTimeInterval(31 * 86400)
    try files.prune(now: later)
    try FileManager.default.moveItem(at: away, to: folder)
    try files.prune(now: later)
    #expect(try Data(contentsOf: photo) == jpeg)
  }

  @Test func cancellationReachesTheRegisteredFileCoordinator() async throws {
    final class Coordinator: NSFileCoordinator {
      let cancelled = OSAllocatedUnfairLock(initialState: false)
      override func cancel() { cancelled.withLock { $0 = true } }
    }
    let cancelled = try await Task {
      try await BackupManager.perform {
        let coordinator = Coordinator()
        _ = try BackupManager.fileCoordinator(coordinator)
        withUnsafeCurrentTask { $0?.cancel() }
        return coordinator.cancelled.withLock { $0 }
      }
    }.value
    #expect(cancelled)
  }

  @Test func expirationAfterPublishingStillCountsTheBackup() async throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(1.0, forKey: BackupScheduler.lastAutoBackupAtKey)
    let directory = self.directory
    let now = Date.now
    try await Task {
      try await BackupScheduler.shared.runDailyCheck(defaults: defaults, now: now, directory: { _ in directory }, backup: { _ in
        withUnsafeCurrentTask { $0?.cancel() }
        return true
      })
    }.value
    #expect(defaults.double(forKey: BackupScheduler.lastAutoBackupAtKey) == now.timeIntervalSince1970)
  }

  @Test func aFutureBackupDateIsDueNow() async throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let now = Date.now
    defaults.set(now.timeIntervalSince1970 + 1, forKey: BackupScheduler.lastAutoBackupAtKey)
    try await BackupScheduler.shared.runDailyCheck(defaults: defaults, now: now,
      directory: { _ in self.directory }, backup: { _ in true })
    #expect(defaults.double(forKey: BackupScheduler.lastAutoBackupAtKey) == now.timeIntervalSince1970)
  }
}
