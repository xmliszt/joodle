import CryptoKit
import Foundation
import ImageIO
import SwiftData
import Testing
@testable import Joodle

@MainActor extension DoodlePhotoTests {
  @Test func theCacheSeparatesEditsSizesAndRestoredCopiesOfAPhoto() async throws {
    let store = try store()
    let slot = try first(store)
    let bytes = try #require(slot.data)
    let link = try #require(slot.photo)
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let cache = PhotoThumbnailCache(directory: folder)
    func thumbnail(_ data: Data, pixels: Int = 120) async throws -> PhotoThumbnail {
      let sources = try await cache.prepare(in: store, pixels: pixels)
      return try #require(PhotoThumbnail(data, sources: sources, size: .calendar))
    }
    let bigger = try await thumbnail(bytes, pixels: 180)
    let original = try await thumbnail(bytes)
    let saved = try #require(try slot.save(paths: [line, line], photo: link, in: store))
    let changed = try #require(saved.data)
    let edit = try await thumbnail(changed)
    let late = PhotoThumbnail.Result(request: original, picture: PhotoPicture(photo: try square(12), lines: try square(12)))
    #expect(late.picture(for: original)?.photo === late.picture.photo)
    #expect(late.picture(for: edit) == nil)
    let sources: PhotoThumbnail.Sources = [SHA256.hash(data: bytes): original.source]
    let mood = try #require(PhotoThumbnail(bytes, sources: sources, size: .borderedCalendar(side: 44)))
    let card = try #require(PhotoThumbnail(bytes, sources: sources, size: .card(120)))
    #expect(late.picture(for: mood)?.photo === late.picture.photo)
    #expect(late.picture(for: card) == nil)
    #expect(PhotoThumbnail.Result(request: card, picture: late.picture).picture(for: mood) == nil)
    #expect(Set([original.name, bigger.name, edit.name]).count == 3)
    #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == [edit.name])
    let context = ModelContext(store)
    context.delete(try #require(context.fetch(FetchDescriptor<DoodlePhoto>()).first))
    let jpeg = try DoodlePhotoJPEG(square: square(100)).data
    context.insert(DoodlePhoto(photoID: link.photoID, imageData: jpeg, createdAt: .now, role: "kept"))
    try context.save()
    let replacement = try await thumbnail(changed)
    #expect(replacement.name != edit.name)
  }

  @Test func aMissingPhotoAppearsAfterImportAndDisappearsAfterDeletion() async throws {
    let store = try store()
    let bytes = try drawing(kept)
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let cache = PhotoThumbnailCache(directory: folder)
    let context = ModelContext(store)
    let entry = DayEntry(body: "", calendarDate: day, drawingData: try JSONEncoder().encode([line]))
    #expect(entry.appendDoodle(drawingData: bytes, thumbnail20: nil, thumbnail200: nil))
    context.insert(entry)
    try context.save()
    func request() async throws -> PhotoThumbnail? {
      let sources = try await cache.prepare(in: store, pixels: 120)
      return PhotoThumbnail(bytes, sources: sources, size: .calendar)
    }
    #expect(try await request() == nil)
    let jpeg = try DoodlePhotoJPEG(square: square(32)).data
    let photo = DoodlePhoto(photoID: kept.photoID, imageData: jpeg, createdAt: .now, role: "kept")
    context.insert(photo)
    try context.save()
    let arrived = try #require(try await request())
    let cancelled = Task {
      withUnsafeCurrentTask { $0?.cancel() }
      return await cache.picture(for: arrived, in: store)
    }
    #expect(await cancelled.value == nil)
    let first = try #require(await cache.picture(for: arrived, in: store))
    #expect(first.photo.width == 120)
    let again = await cache.picture(for: arrived, in: store)
    #expect(first.photo === again?.photo)
    let path = folder.appending(path: arrived.name)
    let savedAt = Date(timeIntervalSince1970: 1000)
    try FileManager.default.setAttributes([.modificationDate: savedAt], ofItemAtPath: path.path)
    let fresh = PhotoThumbnailCache(directory: folder)
    let sources = try await fresh.prepare(in: store, pixels: 120)
    let disk = try #require(await fresh.picture(for: arrived, in: store))
    #expect(disk.photo.width == 120 && disk.lines.width == 120)
    #expect(try path.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate == savedAt)
    let before = try #require(first.photo.dataProvider?.data) as Data
    #expect(before[3] == 0)
    let card = try #require(PhotoThumbnail(bytes, sources: sources, size: .card(120)))
    let detail = try #require(await cache.picture(for: card, in: store))
    let after = try #require(detail.photo.dataProvider?.data) as Data
    // The turned photo covers only a part of this pixel.
    #expect(after[3] > 0)
    #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == [arrived.name])
    context.delete(photo)
    try context.save()
    #expect(try await request() == nil)
    #expect(!FileManager.default.fileExists(atPath: path.path))
  }

  @Test(arguments: [true, false])
  func aColdCalendarWaitsForPreparationWhenItsPNGWasPurgedOrDamaged(damaged: Bool) async throws {
    let store = try store()
    let slot = try first(store)
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let cache = PhotoThumbnailCache(directory: folder)
    let sources = try await cache.prepare(in: store, pixels: 120)
    let bytes = try #require(slot.data)
    let request = try #require(PhotoThumbnail(bytes, sources: sources, size: .calendar))
    let file = folder.appending(path: request.name)
    if damaged {
      try Data([1, 2, 3]).write(to: file)
    } else {
      try FileManager.default.removeItem(at: file)
    }
    let fresh = PhotoThumbnailCache(directory: folder)
    #expect(await fresh.picture(for: request, in: store) == nil)
    #expect(!FileManager.default.fileExists(atPath: file.path))
    _ = try await fresh.prepare(in: store, pixels: 120)
    #expect(await fresh.picture(for: request, in: store) != nil)
  }

  @Test func aFailedCacheWriteIsRetriedWhenTheFolderIsWritable() async throws {
    let store = try store()
    let slot = try first(store)
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    try Data([1]).write(to: folder)
    let cache = PhotoThumbnailCache(directory: folder)
    #expect(try await cache.prepare(in: store, pixels: 120).isEmpty)
    try FileManager.default.removeItem(at: folder)
    let sources = try await cache.prepare(in: store, pixels: 120)
    let bytes = try #require(slot.data)
    let request = try #require(PhotoThumbnail(bytes, sources: sources, size: .calendar))
    #expect(FileManager.default.fileExists(atPath: folder.appending(path: request.name).path))
  }

  @Test func restoredDrawingsCanEscapeThePhotoKey() async throws {
    let store = try store()
    let slot = try first(store)
    let bytes = try #require(slot.data)
    let restored = String(decoding: bytes, as: UTF8.self)
      .replacingOccurrences(of: #""photo""#, with: #""ph\u006fto""#)
    let context = ModelContext(store)
    let entry = try #require(try slot.moveSource(in: context))
    entry.drawingData = Data(restored.utf8)
    try context.save()
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let sources = try await PhotoThumbnailCache(directory: folder).prepare(in: store, pixels: 120)
    #expect(PhotoThumbnail(Data(restored.utf8), sources: sources, size: .calendar) != nil)
    #expect(PhotoThumbnail(bytes, sources: sources, size: .calendar) == nil)
  }

  @Test func aWarmCalendarAgreesWithStorageWhenADuplicateArrivesBeforeItsBytes() async throws {
    let store = try store()
    let slot = try first(store)
    let link = try #require(slot.photo)
    let bytes = try #require(slot.data)
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let cache = PhotoThumbnailCache(directory: folder)
    let warm = try await cache.prepare(in: store, pixels: 120)
    #expect(warm.count == 1)
    let context = ModelContext(store)
    context.insert(DoodlePhoto(photoID: link.photoID, imageData: nil, createdAt: .now, role: "kept"))
    try context.save()
    #expect(try await cache.prepare(in: store, pixels: 120) == warm)
    let jpeg = try #require(try DoodlePhoto.resolve(bytes, in: context)?.imageData)
    context.insert(DoodlePhoto(photoID: link.photoID, imageData: jpeg, createdAt: .now, role: "traced"))
    context.insert(DoodlePhoto(photoID: UUID(), imageData: jpeg, createdAt: .now, role: "kept"))
    try context.save()
    #expect(try await cache.prepare(in: store, pixels: 120) == warm)
    let picture = try #require(PhotoDrawing(bytes))
    let preview = try #require(try await cache.prepareSaved(picture, in: store, pixels: 120))
    #expect(warm[preview.key] == preview.source)
    context.insert(DoodlePhoto(photoID: link.photoID, imageData: jpeg, createdAt: .now, role: "kept"))
    try context.save()
    let copies = try await cache.prepare(in: store, pixels: 120)
    #expect(copies != warm)
    #expect(PhotoThumbnail(bytes, sources: copies, size: .calendar) != nil)
  }

  @Test func theFirstCalendarPictureArrivesBeforeTheWholeBatch() async throws {
    let store = try store()
    let slot = try first(store)
    let context = ModelContext(store)
    let entry = try #require(try slot.moveSource(in: context))
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let cache = PhotoThumbnailCache(directory: folder)
    var link = try #require(slot.photo)
    link.radians += 0.1
    let extra = try drawing(link)
    #expect(entry.appendDoodle(drawingData: extra, thumbnail20: nil, thumbnail200: nil))
    try context.save()
    var updates = [Int]()
    let sources = try await cache.prepare(in: store, pixels: 120) { updates.append($0.count) }
    #expect(updates == [0, 1])
    #expect(sources.count == 2)
  }

  @Test(arguments: [["traced"], ["missing"], ["corrupt"]])
  func invalidRowsDoNotSupplyTheCalendar(roles: [String]) async throws {
    let store = try store()
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let cache = PhotoThumbnailCache(directory: folder)
    let context = ModelContext(store)
    context.insert(DayEntry(body: "", calendarDate: day, drawingData: try drawing(kept)))
    let jpeg = try DoodlePhotoJPEG(square: square(40)).data
    for role in roles {
      let data = role == "missing" ? nil : role == "corrupt" ? Data([2]) : jpeg
      context.insert(DoodlePhoto(photoID: kept.photoID, imageData: data, createdAt: .now,
                                 role: role == "traced" ? role : "kept"))
    }
    try context.save()
    #expect(try await cache.prepare(in: store, pixels: 120).isEmpty)
  }

  @Test func aSavedPreviewMatchesTheFollowingScanButNeverAnotherDrawing() async throws {
    let store = try store()
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let slot = try first(store)
    let data = try #require(slot.data)
    let picture = try #require(PhotoDrawing(data))
    let cache = PhotoThumbnailCache(directory: folder)
    let preview = try #require(try await cache.prepareSaved(picture, in: store, pixels: 120))
    let repeated = try await cache.prepareSaved(picture, in: store, pixels: 120)
    #expect(repeated?.calendar.photo === preview.calendar.photo)
    let sources = try await cache.prepare(in: store, pixels: 120)
    let request = try #require(PhotoThumbnail(data, sources: sources, size: .card(480)))
    #expect(preview.picture(for: request)?.photo === preview.card.photo)
    let mood = try #require(PhotoThumbnail(data, sources: sources, size: .borderedCalendar(side: 44)))
    #expect(preview.picture(for: mood)?.photo === preview.calendar.photo)
    let edited = try #require(try slot.save(paths: [line, line], photo: slot.photo, in: store))
    let changed = try #require(edited.data)
    let next = try await cache.prepare(in: store, pixels: 120)
    let other = try #require(PhotoThumbnail(changed, sources: next, size: .calendar))
    #expect(preview.picture(for: other) == nil)
    try edited.deleteDoodle(in: store)
    #expect(try photos(store).isEmpty)
    #expect(try await cache.prepareSaved(picture, in: store, pixels: 120) == nil)
  }

  @Test(arguments: [0.0, 3, 6, 10, 15])
  func aTinyCalendarPhotoHasSquareCorners(side: CGFloat) {
    let size = PhotoThumbnail.Size.borderedCalendar(side: side)
    #expect(size.radius(pixels: 216) == 0)
  }

  @Test func calendarCornersFollowTheBorderWithoutChangingThePlainPicture() async throws {
    let store = try store()
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let bytes = try #require(try first(store, photo: PhotoLink(role: .kept)).data)
    let cache = PhotoThumbnailCache(directory: folder)
    let sources = try await cache.prepare(in: store, pixels: 420)
    func corner(_ size: PhotoThumbnail.Size) async throws -> Int {
      let request = try #require(PhotoThumbnail(bytes, sources: sources, size: size))
      let photo = try #require(await cache.picture(for: request, in: store)?.photo)
      let data = try #require(photo.dataProvider?.data) as Data
      return try #require((0..<100).first { data[$0 * photo.bytesPerRow + $0 * 4 + 3] > 127 })
    }
    // A circle meets the diagonal at radius × (1 − 1/√2) from each edge.
    #expect(try await corner(.calendar) == 25)
    #expect(try await corner(.borderedCalendar(side: 48)) == 19)
    #expect(try await corner(.borderedCalendar(side: 36)) == 17)
    #expect(try await corner(.calendar) == 25)
  }

  @Test func aCalendarFileWithRoundedCornersIsReplaced() async throws {
    let store = try store()
    let bytes = try #require(try first(store).data)
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let sources = try await PhotoThumbnailCache(directory: folder).prepare(in: store, pixels: 120)
    let name = try #require(PhotoThumbnail(bytes, sources: sources, size: .calendar)).name
    let old = name.replacingOccurrences(of: "-square-outline.png", with: "-wide-outline.png")
    try #require(old != name)
    try FileManager.default.moveItem(at: folder.appending(path: name), to: folder.appending(path: old))
    _ = try await PhotoThumbnailCache(directory: folder).prepare(in: store, pixels: 120)
    #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == [name])
  }

  @Test func aCardHasThinnerLinesThanTheCalendarFromItsFirstPicture() async throws {
    let store = try store()
    let points = [CGPoint(x: 40, y: 100), CGPoint(x: 300, y: 100)]
    let link = PhotoLink(role: .kept)
    let bytes = try drawing(link, lines: [PathData(points: points)])
    let context = ModelContext(store)
    context.insert(DayEntry(body: "", calendarDate: day, drawingData: bytes))
    let jpeg = try DoodlePhotoJPEG(square: square(100)).data
    context.insert(DoodlePhoto(photoID: link.photoID, imageData: jpeg, createdAt: .now, role: "kept"))
    try context.save()
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let cache = PhotoThumbnailCache(directory: folder)
    let photo = try #require(PhotoDrawing(bytes))
    let preview = try #require(try await cache.prepareSaved(photo, in: store, pixels: 684))
    let sources = try await cache.prepare(in: store, pixels: 684)
    func ends(_ size: PhotoThumbnail.Size) async throws -> [Bool] {
      let request = try #require(PhotoThumbnail(bytes, sources: sources, size: size))
      let pictures = [preview.picture(for: request), await cache.picture(for: request, in: store)]
      return try pictures.map { picture in
        let lines = try #require(picture?.lines)
        let alpha = try #require(lines.dataProvider?.data) as Data
        // Three units from the middle of the line.
        return alpha[lines.bytesPerRow * 206 + 340] == 0
      }
    }
    #expect(try await ends(.card(684)) == [true, true])
    #expect(try await ends(.calendar) == [false, false])
  }
}
