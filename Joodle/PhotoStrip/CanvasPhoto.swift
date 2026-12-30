import SwiftData
import SwiftUI

struct CanvasPhoto: Equatable {
  enum Role: Equatable { case traced, kept(PhotoInk) }
  let image: UIImage
  let position: PhotoPosition
  let role: Role

  var ink: PhotoInk? {
    if case .kept(let ink) = role { return ink }
    return nil
  }

  var stop: PhotoStop {
    switch role {
    case .traced: .paper
    case .kept: .kept
    }
  }

  static func result(
    hasLines: Bool, image: UIImage?, position: PhotoPosition, stop: PhotoStop, ink: PhotoInk,
    enabled: Bool, existing: CanvasPhoto?
  ) -> CanvasPhoto? {
    guard hasLines, let image else { return nil }
    guard enabled || (stop == .kept && existing?.stop == .kept && existing?.image === image) else { return nil }
    return CanvasPhoto(image: image, position: position, role: stop == .kept ? .kept(ink) : .traced)
  }
}

struct CanvasPhotoRemoval {
  let entry: PersistentIdentifier
  let doodle: UUID
  let promoted: UUID?

  init?(_ source: DayEntry, index: Int) {
    let doodles = source.doodles
    guard source.canEditDoodles, doodles.indices.contains(index) else { return nil }
    entry = source.persistentModelID
    doodle = doodles[index].id
    promoted = index == 0 ? doodles.dropFirst().first?.id : nil
  }
}

@MainActor
protocol CanvasPhotoStore: AnyObject {
  func load(_ slot: DayEntry.DrawingSlot) -> CanvasPhoto?
  func didRemove(_ removal: CanvasPhotoRemoval, movedTo destination: DayEntry.DrawingSlot?)
  func didDeleteEntries(_ ids: Set<PersistentIdentifier>)
  func save(
    lines: Data?, photo: CanvasPhoto?, to slot: DayEntry.DrawingSlot,
    write: (Data?) throws -> DayEntry.DrawingSlot?
  ) throws -> DayEntry.DrawingSlot?
  var hasTracingPhotos: Bool { get }
  func deleteTracingPhotos() throws
}

extension CanvasPhotoStore {
  func writer(
    for slot: DayEntry.DrawingSlot, expecting original: CanvasPhoto?, in context: ModelContext
  ) throws -> ModelContext? {
    guard load(slot) == original else { return nil }
    let writer = ModelContext(context.container)
    if slot.data != nil, try slot.moveSource(in: writer) == nil { return nil }
    return writer
  }
}

final class MemoryCanvasPhotoStore: CanvasPhotoStore {
  nonisolated init() {}

  private struct Key: Hashable {
    let entry: PersistentIdentifier
    let doodle: UUID

    init(entry: PersistentIdentifier, doodle: UUID) {
      self.entry = entry
      self.doodle = doodle
    }

    init?(_ slot: DayEntry.DrawingSlot) {
      guard let entry = slot.entryID, let doodle = slot.doodleID else { return nil }
      self.entry = entry
      self.doodle = doodle
    }
  }

  private var photos: [Key: (lines: Data, photo: CanvasPhoto)] = [:]

  func load(_ slot: DayEntry.DrawingSlot) -> CanvasPhoto? {
    guard let key = Key(slot), let record = photos[key], record.lines == slot.data else { return nil }
    return record.photo
  }

  func didRemove(_ removal: CanvasPhotoRemoval, movedTo destination: DayEntry.DrawingSlot?) {
    let original = Key(entry: removal.entry, doodle: removal.doodle)
    let removed = photos.removeValue(forKey: original)
    if let destination, let target = Key(destination) { photos[target] = removed }
    // The promoted doodle takes over the date-based primary ID.
    if let promoted = removal.promoted {
      photos[original] = photos.removeValue(forKey: Key(entry: removal.entry, doodle: promoted))
    }
  }

  @discardableResult
  func save(
    lines: Data?, photo: CanvasPhoto?, to slot: DayEntry.DrawingSlot,
    write: (Data?) throws -> DayEntry.DrawingSlot?
  ) rethrows -> DayEntry.DrawingSlot? {
    guard let saved = try write(lines) else { return nil }
    if let key = Key(slot), lines == nil || key == Key(saved) { photos.removeValue(forKey: key) }
    if let key = Key(saved), let lines, let photo { photos[key] = (lines, photo) }
    return saved
  }

  var hasTracingPhotos: Bool { photos.values.contains { $0.photo.stop == .paper } }

  func didDeleteEntries(_ ids: Set<PersistentIdentifier>) {
    photos = photos.filter { !ids.contains($0.key.entry) }
  }

  func deleteTracingPhotos() {
    photos = photos.filter { $0.value.photo.stop == .kept }
  }
}

private struct CanvasPhotosKey: EnvironmentKey {
  static let defaultValue: any CanvasPhotoStore = MemoryCanvasPhotoStore()
}

extension EnvironmentValues {
  var canvasPhotos: any CanvasPhotoStore {
    get { self[CanvasPhotosKey.self] }
    set { self[CanvasPhotosKey.self] = newValue }
  }
}
