import SwiftData
import SwiftUI
import Testing

@testable import Joodle

extension DoodlePhotoTests {
  @MainActor
  func canvas() throws -> StoredCanvasPhotos {
    let traces = UserPreferences.shared.tracedPhotos(isMirrored: { _ in false }, identity: { nil })
    return StoredCanvasPhotos(container: try store(), traces: traces)
  }

  private var pose: PhotoPosition {
    PhotoPosition(zoom: 2.3981, rotation: .radians(7.583), offset: CGSize(width: -19.789, height: 4.1))
  }

  @MainActor
  @Test func undoAfterBackgroundingTheCameraPreservesTheSavedPhoto() throws {
    let store = try canvas()
    let slot = try first(store.container)
    let restored = try #require(try store.load(slot, enabled: true))
    let result = CanvasPhoto.result(hasLines: true, image: nil, position: pose, stop: .tracing,
                                    ink: .white, enabled: true, existing: restored)
    #expect(result == restored)
    let save = CanvasDrawingSave(slot: slot, photo: result, original: restored, encoded: nil)
    #expect(try save.write(nil, via: store, in: store.container.mainContext) == nil)
    #expect(try photos(store.container).first?.photoID == slot.photo?.photoID.uuidString)
  }

  @MainActor
  @Test(arguments: PhotoStop.allCases)
  func restoresTheExactTransformAndRoleAtEachStop(stop: PhotoStop) throws {
    var store = try canvas()
    store.encode = { _ in throw CocoaError(.fileWriteUnknown) }
    let image = UIImage(cgImage: try square(32))
    let photo = try #require(CanvasPhoto.result(
      hasLines: true, image: image, position: pose, stop: stop, ink: .white,
      enabled: true, existing: nil))
    let slot = Slot(date: day, entry: nil, index: 0)
    let saved = try #require(try store.save(slot, paths: [line], photo: photo, replacing: nil,
                                            encoded: EncodedCanvasPhoto(image)))
    let loaded = try #require(try store.load(saved, enabled: true))
    #expect(loaded.position == pose)
    #expect(loaded.stop == (stop == .kept ? .kept : .paper))
    #expect(loaded.ink == (stop == .kept ? .white : nil))
    let hidden = try store.load(saved, enabled: false)
    #expect((hidden != nil) == (stop == .kept))
    #expect(try store.save(saved, paths: nil, photo: loaded, replacing: loaded) == nil)
  }

  @MainActor
  @Test func roleAndPositionEditsDoNotReencodeThePhotoOrChangeAnyLine() throws {
    let store = try canvas()
    let slot = try first(store.container)
    let before = try #require(try store.load(slot, enabled: true))
    let moved = CanvasPhoto(image: before.image, position: pose, role: before.role)
    let positioned = try #require(try store.save(slot, paths: nil, photo: moved, replacing: before))
    #expect(positioned.photo?.photoID == slot.photo?.photoID)
    #expect(try store.load(positioned, enabled: true)?.position == pose)
    let original = try photos(store.container).first?.imageData
    let traced = CanvasPhoto(image: moved.image, position: moved.position, role: .traced)
    let saved = try #require(try store.save(positioned, paths: nil, photo: traced, replacing: moved))
    #expect(saved.photo?.role == .traced && saved.photo?.ink == nil)
    #expect(saved.photo?.photoID != positioned.photo?.photoID)
    let rows = try photos(store.container)
    #expect(rows.count == 1 && rows.first?.imageData == original)
    let data = try #require(saved.data)
    #expect(try JSONDecoder().decode([PathData].self, from: data).first?.points == line.points)
    let kept = CanvasPhoto(image: moved.image, position: pose, role: .kept(.white))
    let restored = try #require(try store.save(saved, paths: nil, photo: kept, replacing: traced))
    #expect(try store.load(restored, enabled: false)?.ink == .white)
  }

  @MainActor
  @Test func aTraceDeletedWhileEditingCanStillBeKeptFromMemory() throws {
    let store = try canvas()
    let slot = try first(store.container, photo: PhotoLink(role: .traced))
    let original = try #require(try store.load(slot, enabled: true))
    let writer = ModelContext(store.container)
    try writer.fetch(FetchDescriptor<DoodlePhoto>()).forEach(writer.delete)
    try writer.save()
    let photo = CanvasPhoto(image: original.image, position: original.position, role: .kept(.white))
    let saved = try #require(try store.save(slot, paths: nil, photo: photo, replacing: original))
    #expect(saved.photo?.photoID != slot.photo?.photoID)
    #expect(try photos(store.container).count == 1)
    #expect(try store.load(saved, enabled: false)?.ink == .white)
  }

  @MainActor
  @Test func aTraceDeletedWhileEditingStaysDeletedWhenOnlyLinesAreAdded() throws {
    let store = try canvas()
    let slot = try first(store.container, photo: PhotoLink(role: .traced))
    let original = try #require(try store.load(slot, enabled: true))
    let writer = ModelContext(store.container)
    try writer.fetch(FetchDescriptor<DoodlePhoto>()).forEach(writer.delete)
    try writer.save()
    let saved = try #require(try store.save(slot, paths: [line, line], photo: original, replacing: original))
    #expect(try JSONDecoder().decode([PathData].self, from: #require(saved.data)).count == 2)
    #expect(try photos(store.container).isEmpty)
  }

  @MainActor
  @Test func replacementUsesOnlyTheNewImageAndClearingRetiresItsRow() throws {
    let store = try canvas()
    let slot = try first(store.container)
    let original = try #require(try store.load(slot, enabled: true))
    let photo = CanvasPhoto(image: UIImage(cgImage: try square(32)), position: pose, role: .traced)
    let saved = try #require(try store.save(slot, paths: nil, photo: photo, replacing: original,
                                            encoded: EncodedCanvasPhoto(original.image)))
    #expect(saved.photo?.photoID != slot.photo?.photoID)
    #expect(try photos(store.container).count == 1)
    #expect(try store.load(saved, enabled: true)?.image.cgImage?.width == 32)
    let cleared = try #require(try store.save(saved, paths: [], photo: nil, replacing: photo))
    #expect(cleared.data == nil)
    #expect(try photos(store.container).isEmpty)
  }

  @MainActor
  @Test func missingPixelsKeepTheirLinkOnAStrokeEditAndAppearOnlyOnANewLoad() throws {
    let store = try canvas()
    var stroke = line
    stroke.photo = kept
    let context = ModelContext(store.container)
    let entry = DayEntry(body: "", calendarDate: day, drawingData: try JSONEncoder().encode([stroke]))
    context.insert(entry)
    try context.save()
    let slot = Slot(date: day, entry: entry, index: 0)
    let snapshot = try store.load(slot, enabled: true)
    #expect(snapshot == nil)
    let save = CanvasDrawingSave(slot: slot, photo: nil, original: nil, encoded: nil)
    let updated = try #require(try save.write([line, line], via: store, in: context))
    #expect(updated.photo == kept)
    let jpeg = try DoodlePhotoJPEG(square: square(32))
    context.insert(DoodlePhoto(photoID: kept.photoID, imageData: jpeg.data, createdAt: .now, role: "kept"))
    try context.save()
    #expect(try store.load(updated, enabled: true)?.ink == .black)
  }

  @MainActor
  @Test func noStrokesSkipEncodingAndFailedReplacementPreservesTheExistingDoodle() throws {
    let store = try canvas()
    let empty = Slot(date: day, entry: nil, index: 0)
    let invalid = CanvasPhoto(image: UIImage(), position: pose, role: .traced)
    #expect(try store.save(empty, paths: [], photo: invalid, replacing: nil) == nil)
    #expect(try store.save(empty, paths: nil, photo: invalid, replacing: nil) == nil)
    let saved = try first(store.container)
    let loaded = try store.load(saved, enabled: true)
    #expect(throws: CocoaError.self) {
      try store.save(saved, paths: [line, line], photo: invalid, replacing: loaded)
    }
    #expect(try photos(store.container).count == 1)
    #expect(try saved.moveSource(in: ModelContext(store.container)) != nil)
  }
}
