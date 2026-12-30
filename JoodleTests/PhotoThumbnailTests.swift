import Foundation
import ImageIO
import SwiftData
import Testing
@testable import Joodle

extension DoodlePhotoTests {
  @Test func theCacheSeparatesEditsSizesAndRestoredCopiesOfAPhoto() async throws {
    let store = try store()
    let slot = try first(store)
    let bytes = try #require(slot.data)
    let link = try #require(slot.photo)
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let cache = PhotoThumbnailCache(directory: folder)
    let rows = try await cache.sources(in: store)
    let original = try #require(PhotoThumbnail(bytes, sources: rows, size: .calendar(120)))
    let bigger = try #require(PhotoThumbnail(bytes, sources: rows, size: .card(180)))
    let card = try #require(PhotoThumbnail(bytes, sources: rows, size: .card(120)))
    let lines = try drawing(link, lines: [line, line])
    let edit = try #require(PhotoThumbnail(lines, sources: rows, size: .calendar(120)))
    let late = PhotoThumbnail.Result(request: original, image: try square(12))
    #expect(late.image(for: original) === late.image)
    #expect(late.image(for: edit) == nil)
    #expect(Set([original.fileName, bigger.fileName, card.fileName, edit.fileName]).count == 4)
    let context = ModelContext(store)
    context.delete(try #require(context.fetch(FetchDescriptor<DoodlePhoto>()).first))
    context.insert(DoodlePhoto(photoID: link.photoID, imageData: Data([2]), createdAt: .now, role: "kept"))
    try context.save()
    let restored = try await cache.sources(in: store)
    let replacement = try #require(PhotoThumbnail(bytes, sources: restored, size: .calendar(120)))
    #expect(replacement.fileName != original.fileName)
  }

  @Test func aMissingPhotoAppearsAfterImportAndDisappearsAfterDeletion() async throws {
    let store = try store()
    let bytes = try drawing(kept)
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let cache = PhotoThumbnailCache(directory: folder)
    let context = ModelContext(store)
    func request() async throws -> PhotoThumbnail? {
      let sources = try await cache.sources(in: store)
      return PhotoThumbnail(bytes, sources: sources, size: .calendar(120))
    }
    #expect(try await request() == nil)
    let jpeg = try DoodlePhotoJPEG(square: square(32)).data
    let photo = DoodlePhoto(photoID: kept.photoID, imageData: jpeg, createdAt: .now, role: "kept")
    context.insert(photo)
    try context.save()
    let arrived = try #require(try await request())
    let cancelled = Task {
      withUnsafeCurrentTask { $0?.cancel() }
      return await cache.image(for: arrived, in: store)
    }
    #expect(await cancelled.value == nil)
    let first = try #require(await cache.image(for: arrived, in: store))
    #expect(first.width == 120)
    let again = await cache.image(for: arrived, in: store)
    #expect(first === again)
    let path = folder.appending(path: arrived.fileName)
    #expect(FileManager.default.fileExists(atPath: path.path))
    let savedAt = Date(timeIntervalSince1970: 1000)
    try FileManager.default.setAttributes([.modificationDate: savedAt], ofItemAtPath: path.path)
    let fresh = PhotoThumbnailCache(directory: folder)
    #expect(try await fresh.sources(in: store)[kept.photoID.uuidString] == arrived.source)
    let disk = try #require(await fresh.image(for: arrived, in: store))
    #expect(disk.width == 120)
    #expect(try path.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate == savedAt)
    let before = try #require(first.dataProvider?.data) as Data
    #expect(before[3] == 0)
    let card = try #require(PhotoThumbnail(bytes, sources: [kept.photoID.uuidString: arrived.source], size: .card(120)))
    let detail = try #require(await cache.image(for: card, in: store))
    let after = try #require(detail.dataProvider?.data) as Data
    #expect(after[3] == 255)
    #expect(!FileManager.default.fileExists(atPath: folder.appending(path: card.fileName).path))
    context.delete(photo)
    try context.save()
    #expect(try await request() == nil)
    #expect(!FileManager.default.fileExists(atPath: path.path))
  }

  @Test func aPhotoWithoutItsPixelsDoesNotMatchTheDrawing() async throws {
    let store = try store()
    let context = ModelContext(store)
    context.insert(DoodlePhoto(photoID: kept.photoID, imageData: nil, createdAt: .now, role: "kept"))
    try context.save()
    let cache = PhotoThumbnailCache(directory: URL.temporaryDirectory.appending(path: UUID().uuidString))
    #expect(try await cache.sources(in: store).isEmpty)
  }

  @Test(arguments: [["traced"], ["kept", "kept"]])
  func anAmbiguousOrTracedPhotoCannotSupplyACachedPicture(roles: [String]) async throws {
    let store = try store()
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    let cache = PhotoThumbnailCache(directory: folder)
    let context = ModelContext(store)
    for role in roles {
      context.insert(DoodlePhoto(photoID: kept.photoID, imageData: Data([2]), createdAt: .now, role: role))
    }
    try context.save()
    #expect(try await cache.sources(in: store).isEmpty)
  }
}
