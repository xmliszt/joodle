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
      let copy = try BackupDrawings(rows)
      #expect(copy.photoIDs == [kept.photoID])
      let primary = try #require(copy.rows.first?.drawingData)
      let extras = try JSONDecoder().decode([Doodle].self, from: #require(copy.rows.first?.extraDoodlesData))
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
}
