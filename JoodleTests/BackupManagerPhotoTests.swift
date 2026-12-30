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
}
