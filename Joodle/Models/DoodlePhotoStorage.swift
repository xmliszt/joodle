import Foundation
import SwiftData

extension DayEntry.DrawingSlot {
  enum PhotoError: Error { case invalidLink, missingImage, staleDrawing }

  var photo: PhotoLink? { data.flatMap(PhotoLink.read) }

  /// Save all strokes and the first stroke's photo in one transaction.
  func save(
    paths: [PathData], photo placement: PhotoLink?, newImage: DoodlePhotoJPEG? = nil,
    in container: ModelContainer, traces: TracedPhotoDeletion? = nil,
    requireEmptySlot: Bool = false,
    commit: (ModelContext) throws -> Void = { try $0.save() }
  ) throws -> Self? {
    let writer = ModelContext(container)
    writer.autosaveEnabled = false
    if newImage != nil, data != nil, try moveSource(in: writer) == nil { throw PhotoError.staleDrawing }
    var strokes = paths.filter { !$0.points.isEmpty }.map { PathData(points: $0.points, isDot: $0.isDot) }
    if !strokes.isEmpty, var link = placement {
      guard link.isValid else { throw PhotoError.invalidLink }
      var pixels = newImage?.data
      if pixels == nil {
        guard let photo, photo.photoID == link.photoID else { throw PhotoError.invalidLink }
        if link.role != photo.role {
          guard let data, let previous = try DoodlePhoto.resolve(data, in: writer, editing: true)
          else { throw PhotoError.missingImage }
          pixels = previous.imageData
        }
      }
      if let pixels {
        link.photoID = UUID()
        let createdAt = link.role == .traced ? (traces ?? UserPreferences.shared.tracedPhotos()).creationDate() : Date.now
        writer.insert(DoodlePhoto(photoID: link.photoID, imageData: pixels, createdAt: createdAt, role: link.role.rawValue))
      }
      strokes[0].photo = link
    }
    let bytes = strokes.isEmpty ? nil : try JSONEncoder().encode(strokes)
    return try save(bytes, in: writer, requireEmptySlot: requireEmptySlot, commit: commit)
  }
}

extension DoodlePhoto {
  /// Only consider links this write removed. Other photos can be waiting for their days to sync.
  static func deleteUnlinked(_ drawings: [Data], keeping replacement: Data? = nil, in context: ModelContext) throws {
    // A newer version can still reference these pixels even if its placement cannot be read.
    struct Reference: Decodable {
      let photoID: UUID
      let role: String?
    }
    struct Stroke: Decodable { let photo: Reference? }
    func reference(_ data: Data) -> Reference? {
      let strokes = try? JSONDecoder().decode([Stroke].self, from: data)
      return strokes?.first?.photo
    }

    let removed = drawings.compactMap(reference)
    guard !removed.isEmpty else { return }
    let kept = replacement.flatMap(reference)?.photoID
    let links = removed.filter { $0.photoID != kept && $0.role.flatMap(PhotoLink.Role.init(rawValue:)) != nil }
    guard !links.isEmpty else { return }
    var remaining = Set<UUID>()
    for entry in try context.fetch(FetchDescriptor<DayEntry>()) where !entry.isDeleted {
      guard entry.canEditDoodles else { return }
      remaining.formUnion(entry.doodles.compactMap { reference($0.drawingData)?.photoID })
    }
    for link in links where !remaining.contains(link.photoID) {
      let id = link.photoID.uuidString
      let rows = try context.fetch(FetchDescriptor<DoodlePhoto>(predicate: #Predicate { $0.photoID == id }))
      for row in rows where row.role == link.role { context.delete(row) }
    }
  }

  static func deleteEntries(_ entries: [DayEntry], in context: ModelContext) throws {
    let removed = entries.flatMap(\.doodles).map(\.drawingData)
    entries.forEach(context.delete)
    try deleteUnlinked(removed, in: context)
  }
}
