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

@MainActor
protocol CanvasPhotoStore: AnyObject {
  func load(_ slot: DayEntry.DrawingSlot, doodles: [UUID]) -> CanvasPhoto?
  func save(
    lines: Data?, photo: CanvasPhoto?, to slot: DayEntry.DrawingSlot,
    write: (Data?) throws -> DayEntry.DrawingSlot?
  ) throws -> DayEntry.DrawingSlot?
  var hasTracingPhotos: Bool { get }
  func deleteTracingPhotos() throws
}

final class MemoryCanvasPhotoStore: CanvasPhotoStore {
  nonisolated init() {}

  private struct Key: Hashable {
    let entry: PersistentIdentifier
    let doodle: UUID

    init?(_ slot: DayEntry.DrawingSlot) {
      guard let entry = slot.entryID, let doodle = slot.doodleID else { return nil }
      self.entry = entry
      self.doodle = doodle
    }
  }

  private var photos: [Key: (lines: Data, photo: CanvasPhoto)] = [:]

  func load(_ slot: DayEntry.DrawingSlot, doodles: [UUID]) -> CanvasPhoto? {
    guard let key = Key(slot), let record = photos[key], record.lines == slot.data else { return nil }
    // A promoted doodle inherits its predecessor's date-based ID. Equal lines cannot disambiguate them.
    let removed = photos.filter { $0.key.entry == key.entry && !doodles.contains($0.key.doodle) }
    if slot.index == 0, removed.values.contains(where: { $0.lines == slot.data }) {
      for id in removed.keys { photos.removeValue(forKey: id) }
      photos.removeValue(forKey: key)
      return nil
    }
    return record.photo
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
