import SwiftData
import SwiftUI

struct CanvasPhoto {
  enum Role { case traced, kept(PhotoInk) }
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
  func load(_ slot: DayEntry.DrawingSlot) -> CanvasPhoto?
  func save(lines: Data?, photo: CanvasPhoto?, from original: DayEntry.DrawingSlot, to saved: DayEntry.DrawingSlot)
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

  func load(_ slot: DayEntry.DrawingSlot) -> CanvasPhoto? {
    guard let key = Key(slot), let record = photos[key], record.lines == slot.data else { return nil }
    return record.photo
  }

  func save(lines: Data?, photo: CanvasPhoto?, from original: DayEntry.DrawingSlot, to saved: DayEntry.DrawingSlot) {
    if let key = Key(original) { photos.removeValue(forKey: key) }
    if let key = Key(saved), let lines, let photo { photos[key] = (lines, photo) }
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
