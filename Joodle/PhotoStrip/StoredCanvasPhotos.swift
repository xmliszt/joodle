import SwiftData
import SwiftUI

extension DayEntry.DrawingSlot {
  func isFullDayAppend(in context: ModelContext) throws -> Bool {
    guard data == nil else { return false }
    return try DayEntry.records(on: date, in: context).contains { $0.doodleCount >= DayEntry.maxDoodlesPerDay }
  }
}

struct EncodedCanvasPhoto {
  let image: UIImage
  let jpeg: DoodlePhotoJPEG

  init(_ image: UIImage) throws {
    guard let square = image.cgImage else { throw CocoaError(.fileWriteUnknown) }
    self.image = image
    jpeg = try DoodlePhotoJPEG(square: square)
  }
}

@MainActor
protocol CanvasPhotoStoring {
  func load(_ slot: DayEntry.DrawingSlot, enabled: Bool) throws -> CanvasPhoto?
  func save(
    _ slot: DayEntry.DrawingSlot, paths: [PathData]?, photo: CanvasPhoto?,
    replacing original: CanvasPhoto?, encoded: EncodedCanvasPhoto?
  ) throws -> DayEntry.DrawingSlot?
}

struct StoredCanvasPhotos: CanvasPhotoStoring {
  let container: ModelContainer
  let traces: TracedPhotoDeletion
  var encode: (UIImage) throws -> DoodlePhotoJPEG = { try EncodedCanvasPhoto($0).jpeg }

  func load(_ slot: DayEntry.DrawingSlot, enabled: Bool) throws -> CanvasPhoto? {
    guard let data = slot.data,
          let resolved = try DoodlePhoto.resolve(data, in: ModelContext(container), editing: enabled),
          let image = UIImage(data: resolved.imageData) else { return nil }
    let link = resolved.link
    return CanvasPhoto(
      image: image,
      position: .init(zoom: link.zoom, rotation: .radians(link.radians),
                      offset: CGSize(width: link.dx, height: link.dy)),
      role: link.ink.map(CanvasPhoto.Role.kept) ?? .traced)
  }

  /// Pass nil to preserve saved strokes or an empty list to clear them.
  func save(
    _ slot: DayEntry.DrawingSlot, paths: [PathData]?, photo: CanvasPhoto?,
    replacing original: CanvasPhoto?, encoded: EncodedCanvasPhoto? = nil
  ) throws -> DayEntry.DrawingSlot? {
    guard paths != nil || photo != original else { return nil }
    guard try !slot.isFullDayAppend(in: container.mainContext) else { return nil }
    let strokes: [PathData]
    if let paths {
      strokes = paths
    } else if let data = slot.data {
      strokes = try JSONDecoder().decode([PathData].self, from: data)
    } else {
      return nil
    }

    // Keep a missing photo's link when the user edits the lines before its pixels arrive.
    var link = original == nil ? slot.photo : nil
    var pixels: DoodlePhotoJPEG?
    if let photo, strokes.contains(where: { !$0.points.isEmpty }) {
      let position = photo.position
      let photoID = slot.photo?.photoID ?? UUID()
      link = PhotoLink(
        photoID: photoID, role: photo.stop == .kept ? .kept : .traced,
        zoom: position.zoom, radians: position.rotation.radians,
        dx: position.offset.width, dy: position.offset.height, ink: photo.ink)
      if try original?.image !== photo.image || DoodlePhoto.rows(for: photoID, in: ModelContext(container)).isEmpty {
        if let encoded, encoded.image === photo.image {
          pixels = encoded.jpeg
        } else {
          pixels = try encode(photo.image)
        }
      }
    }
    return try slot.save(paths: strokes, photo: link, newImage: pixels, in: container, traces: traces)
  }
}
