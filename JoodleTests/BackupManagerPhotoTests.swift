import CoreGraphics
import Foundation
import SwiftData
import Testing
@testable import Joodle

final class BackupManagerPhotoTests {
  private let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
  private let day: CalendarDate = "2026-12-30"
  private let manager = BackupManager.shared
  private let kept = PhotoLink(role: .kept, zoom: 2, radians: 0.4, dx: 11, dy: -7, ink: .white)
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

  @Test func tracedLinksAreRemovedFromEitherSlotWithoutChangingTheJournal() throws {
    for (first, second) in [(kept, traced), (traced, kept)] {
      let entry = DayEntry(body: "note", calendarDate: day, drawingData: try drawing(first))
      entry.appendDoodle(drawingData: try drawing(second), thumbnail20: Data([1]), thumbnail200: nil)
      let data = try manager.serializeEntries([entry], moods: [])
      let rows = try JSONDecoder().decode([DayEntryDTO].self, from: data)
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
    let date = Date(timeIntervalSince1970: 1000)
    try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: file.path)
    try files.write([kept.photoID], from: nil)
    #expect(try file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate == date)
    try FileManager.default.removeItem(at: file)
    try files.write([kept.photoID], from: context.container)
    #expect(try Data(contentsOf: file) == jpeg)
  }

  @Test(arguments: ["missing", "duplicate", "traced", "future", "damaged"])
  func anUnavailableOrAmbiguousKeptPhotoIsNeverCopied(reason: String) throws {
    switch reason {
    case "missing": break
    case "duplicate":
      addPhoto(kept)
      addPhoto(kept)
    case "damaged": addPhoto(kept, data: Data([2]))
    default: addPhoto(kept, role: reason)
    }
    try context.save()
    #expect(throws: CocoaError.self) { try files.write([kept.photoID], from: context.container) }
    #expect(!FileManager.default.fileExists(atPath: files.url(for: kept.photoID).path))
  }

  @Test func aDirectoryCannotStandInForAJPEG() throws {
    try FileManager.default.createDirectory(at: files.url(for: kept.photoID), withIntermediateDirectories: true)
    #expect(throws: CocoaError.self) { try files.write([kept.photoID], from: nil) }
  }

  private func backUp(_ links: [PhotoLink], now: Date = .now) throws -> URL {
    let entry = DayEntry(body: "from backup", calendarDate: day)
    for link in links {
      entry.appendDoodle(drawingData: try drawing(link), thumbnail20: nil, thumbnail200: nil)
    }
    context.insert(entry)
    try context.save()
    return try manager.writeBackup([entry], moods: [], to: directory, now: now)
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

  @Test func aFailedPhotoWriteCannotReplaceTheLastGoodBackupOrPublishAnother() throws {
    let good = try backUp([], now: Date(timeIntervalSince1970: 123))
    let data = try Data(contentsOf: good)
    addPhoto(kept)
    try Data([0]).write(to: files.url(for: kept.photoID).deletingLastPathComponent())
    for second in [123, 124] {
      #expect(throws: CocoaError.self) {
        try backUp([kept], now: Date(timeIntervalSince1970: TimeInterval(second)))
      }
    }
    #expect(try manager.listBackups(in: directory).map(\.url.lastPathComponent) == [good.lastPathComponent])
    #expect(try Data(contentsOf: good) == data)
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
    try files.prune(prefix: BackupManager.backupFilePrefix, now: now.addingTimeInterval(1))
    #expect(!fm.fileExists(atPath: old.path))
    #expect(!fm.fileExists(atPath: late.path))
    #expect(fm.fileExists(atPath: original.path))
  }

  @Test(arguments: ["broken.json", ".pending.json.icloud"])
  func anUnreadableBackupStopsAllCleanup(name: String) throws {
    addPhoto(kept)
    let old = try backUp([kept])
    try manager.deleteBackup(at: old)
    let file = files.url(for: kept.photoID)
    try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1)], ofItemAtPath: file.path)
    try Data([1]).write(to: directory.appendingPathComponent(name))
    for second in 1...8 { _ = try backUp([], now: Date.now.addingTimeInterval(TimeInterval(second))) }
    #expect(FileManager.default.fileExists(atPath: file.path))
    #expect(try manager.listBackups(in: directory).count == 8)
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
      try manager.restoreBackup(plan, into: store) { _ in throw CocoaError(.fileWriteOutOfSpace) }
    }
    let unchanged = ModelContext(store)
    #expect(try unchanged.fetch(FetchDescriptor<DayEntry>()).map(\.body) == ["old"])
    #expect(try BackupPhotoFiles.rows(for: kept.photoID, in: unchanged).isEmpty)
    #expect(try BackupPhotoFiles.rows(for: traced.photoID, in: unchanged).count == 1)

    _ = try manager.restoreBackup(plan, into: store)
    let reader = ModelContext(store)
    let restored = try #require(try reader.fetch(FetchDescriptor<DayEntry>()).first)
    #expect(restored.doodles.compactMap { PhotoLink.read($0.drawingData) } == [kept, kept])
    #expect(try BackupPhotoFiles.rows(for: kept.photoID, in: reader).map(\.imageData) == [jpeg])
    #expect(try BackupPhotoFiles.rows(for: traced.photoID, in: reader).isEmpty)
    #expect(try BackupPhotoFiles.rows(for: unrelated, in: reader).count == 1)
  }

  @Test(arguments: [true, false])
  func missingOrDamagedPhotosNeedConsentAndLeaveOnlyLines(damaged: Bool) throws {
    addPhoto(kept)
    let other = PhotoLink(role: .kept, ink: .black)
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
    #expect(throws: CocoaError.self) { try manager.restoreBackup(from: url, into: store) }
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
    _ = try manager.restoreBackup(from: url, into: context.container)
    let rows = try ModelContext(context.container).fetch(FetchDescriptor<DoodlePhoto>())
    #expect(rows.map(\.persistentModelID) == [original.persistentModelID])
  }

  @Test func aPhotoLostAfterConfirmationAbortsBeforeReplacingAnything() throws {
    addPhoto(kept)
    let url = try backUp([kept])
    let store = try journal()
    let writer = ModelContext(store)
    writer.insert(DayEntry(body: "old", calendarDate: day))
    try writer.save()
    let plan = try manager.prepareRestore(from: url, into: store)
    try FileManager.default.removeItem(at: files.url(for: kept.photoID))
    #expect(throws: CocoaError.self) { try manager.restoreBackup(plan, into: store) }
    #expect(try ModelContext(store).fetch(FetchDescriptor<DayEntry>()).map(\.body) == ["old"])
  }

  @Test func aMoodOnlyRestorePreservesBothKindsOfPhotos() throws {
    addPhoto(kept)
    addPhoto(traced, role: "traced")
    _ = try backUp([kept, traced])
    let mood = DayMood(calendarDate: day, moodRawValue: "good", updatedAt: .now)
    let url = try manager.writeBackup([], moods: [mood], to: directory)
    let result = try manager.restoreBackup(from: url, into: context.container)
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
    _ = try manager.restoreBackup(from: url, into: target)
    #expect(try BackupPhotoFiles.rows(for: kept.photoID, in: ModelContext(target)).map(\.imageData) == [jpeg])
  }

  @Test(arguments: ["traced", "future", "duplicate"])
  func conflictingLocalIDsNeverBecomeKeptPhotos(reason: String) throws {
    addPhoto(kept)
    let url = try backUp([kept])
    let target = try journal()
    let writer = ModelContext(target)
    let roles = reason == "duplicate" ? ["kept", "kept"] : [reason]
    for role in roles {
      writer.insert(DoodlePhoto(photoID: kept.photoID, imageData: jpeg, createdAt: .now, role: role))
    }
    try writer.save()
    let plan = try manager.prepareRestore(from: url, into: target)
    #expect(plan.missingPhotoCount == 1)
    _ = try manager.restoreBackup(plan, into: target)
    let reader = ModelContext(target)
    #expect(try reader.fetch(FetchDescriptor<DoodlePhoto>()).compactMap(\.role) == roles)
    #expect(try reader.fetch(FetchDescriptor<DayEntry>()).first?.drawingData.flatMap(PhotoLink.read) == nil)
  }

  @Test func a215BackupRestoresLinesAndRemovesOnlyDisplacedPhotos() throws {
    addPhoto(kept)
    _ = try backUp([kept])
    let url = directory.appendingPathComponent("old.json")
    let bytes = Data(#"[{"points":[[0,0],[3,4]],"isDot":false}]"#.utf8)
    let json = #"[{"body":"earlier","createdAt":764726400,"drawingData":"\#(bytes.base64EncodedString())"}]"#
    try Data(json.utf8).write(to: url)
    _ = try manager.restoreBackup(from: url, into: context.container)
    let reader = ModelContext(context.container)
    #expect(try reader.fetch(FetchDescriptor<DayEntry>()).map(\.drawingData) == [bytes])
    #expect(try reader.fetchCount(FetchDescriptor<DoodlePhoto>()) == 0)
  }

  @Test(arguments: [URLUbiquitousItemDownloadingStatus.current, .notDownloaded])
  func cloudFilesAreDownloadedBeforeReadingWhenNeeded(state: URLUbiquitousItemDownloadingStatus) throws {
    let file = directory.appendingPathComponent("cloud.jpg")
    if state == .current { try jpeg.write(to: file) }
    var downloaded = false
    let data = try BackupPhotoFiles.read(file, status: { _ in state }, download: { url in
      downloaded = true
      try jpeg.write(to: url)
    })
    #expect(downloaded == (state == .notDownloaded))
    #expect(data == jpeg)
  }

  @Test func aPhotoWithNoInkCannotReplaceTheJournal() throws {
    let url = directory.appendingPathComponent("empty.json")
    var empty = PathData(points: [])
    empty.photo = kept
    let bytes = try JSONEncoder().encode([empty])
    let json = #"[{"body":"","createdAt":764726400,"drawingData":"\#(bytes.base64EncodedString())"}]"#
    try Data(json.utf8).write(to: url)
    #expect(throws: CocoaError.self) { try manager.prepareRestore(from: url, into: context.container) }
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

  @Test func anEscapedKeyOrAnExtraStrokeCannotCarryATraceIntoTheBackup() throws {
    var primary = PathData(points: [.zero])
    var second = PathData(points: [CGPoint(x: 1, y: 1)])
    second.photo = traced
    for link in [kept, traced] {
      primary.photo = link
      let json = String(decoding: try JSONEncoder().encode([primary, second]), as: UTF8.self)
      let bytes = Data(json.replacingOccurrences(of: #""photo""#, with: #""\u0070hoto""#).utf8)
      let entry = DayEntry(body: "", calendarDate: day, drawingData: bytes)
      let output = try manager.serializeEntries([entry], moods: [])
      let result = try #require(try JSONDecoder().decode([DayEntryDTO].self, from: output).first?.drawingData)
      let paths = try JSONDecoder().decode([PathData].self, from: result)
      #expect(paths.map(\.photo) == [link == kept ? kept : nil, nil])
    }
  }

  @Test func aMalformedTraceOnALaterStrokeIsRemovedWithoutChangingTheFirstLink() throws {
    var strokes = try #require(try JSONSerialization.jsonObject(with: drawing(kept)) as? [[String: Any]])
    strokes.append(["points": [[1, 2]], "photo": ["role": "traced", "photoID": traced.photoID.uuidString]])
    let bytes = try JSONSerialization.data(withJSONObject: strokes)
    let entry = DayEntry(body: "", calendarDate: day, drawingData: bytes)
    let data = try manager.serializeEntries([entry], moods: [])
    let output = try #require(try JSONDecoder().decode([DayEntryDTO].self, from: data).first?.drawingData)
    #expect(PhotoLink.read(output) == kept)
    let saved = try #require(try JSONSerialization.jsonObject(with: output) as? [[String: Any]])
    #expect(saved.count == 2)
    #expect(saved.last?["photo"] == nil)
  }

  @Test func aWideDrawingCannotCarryATraceIntoTheBackup() throws {
    let bytes = try #require(String(decoding: try drawing(traced), as: UTF8.self).data(using: .utf16))
    let entry = DayEntry(body: "", calendarDate: day, drawingData: bytes)
    let data = try manager.serializeEntries([entry], moods: [])
    let output = try #require(try JSONDecoder().decode([DayEntryDTO].self, from: data).first?.drawingData)
    #expect(PhotoLink.read(output) == nil)
    #expect(try JSONDecoder().decode([PathData].self, from: output).first?.points == [.zero, CGPoint(x: 14, y: 20)])
  }
}
