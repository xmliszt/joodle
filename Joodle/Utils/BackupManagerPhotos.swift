import Foundation
import ImageIO
import SwiftData

extension DayEntryDTO {
  mutating func updateDrawings(_ transform: (Data) throws -> Data) throws {
    drawingData = try drawingData.map(transform)
    guard let extraDoodlesData, !extraDoodlesData.isEmpty else { return }
    var extras = try JSONDecoder().decode([Doodle].self, from: extraDoodlesData)
    var changed = false
    for index in extras.indices {
      let bytes = try transform(extras[index].drawingData)
      if bytes != extras[index].drawingData {
        changed = true
        extras[index].drawingData = bytes
      }
    }
    if changed { self.extraDoodlesData = try JSONEncoder().encode(extras) }
  }
}

struct BackupDrawings {
  let rows: [DayEntryDTO]
  let photoIDs: Set<UUID>

  init(_ entries: [DayEntryDTO], excluding missing: Set<UUID> = []) throws {
    var ids = Set<UUID>()
    var rows = entries
    for index in rows.indices {
      try rows[index].updateDrawings { bytes in
        guard bytes.range(of: Data(#""photo""#.utf8)) != nil else { return bytes }
        if let link = PhotoLink.read(bytes), link.role == .kept, !missing.contains(link.photoID) {
          ids.insert(link.photoID)
          return bytes
        }
        var paths = try JSONDecoder().decode([PathData].self, from: bytes)
        for index in paths.indices { paths[index].photo = nil }
        return try JSONEncoder().encode(paths)
      }
    }
    self.rows = rows
    photoIDs = ids
  }
}

struct BackupPhotoFiles {
  let directory: URL

  private var folder: URL { directory.appendingPathComponent("Photos", isDirectory: true) }

  func url(for id: UUID) -> URL {
    folder.appendingPathComponent(id.uuidString + ".jpg")
  }

  static func isImage(_ bytes: Data) -> Bool {
    let options = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceThumbnailMaxPixelSize: 1,
      kCGImageSourceShouldCacheImmediately: true
    ] as CFDictionary
    guard let source = CGImageSourceCreateWithData(bytes as CFData, nil),
          CGImageSourceCreateThumbnailAtIndex(source, 0, options) != nil else { return false }
    return CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete
  }

  static func rows(for id: UUID, in context: ModelContext) throws -> [DoodlePhoto] {
    let key = id.uuidString
    return try context.fetch(FetchDescriptor<DoodlePhoto>(predicate: #Predicate { $0.photoID == key }))
  }

  func write(_ ids: Set<UUID>, from container: ModelContainer?) throws {
    let fm = FileManager.default
    guard !ids.isEmpty else { return }
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    for id in ids {
      try Task.checkCancellation()
      let file = url(for: id)
      if fm.fileExists(atPath: file.path) {
        guard try file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
          throw CocoaError(.fileWriteFileExists)
        }
        continue
      }
      try autoreleasepool {
        guard let container else { throw CocoaError(.fileReadNoSuchFile) }
        let context = ModelContext(container)
        let rows = try Self.rows(for: id, in: context)
        guard rows.count == 1, let row = rows.first, row.role == "kept",
              let bytes = row.imageData, Self.isImage(bytes) else { throw CocoaError(.fileReadCorruptFile) }
        try bytes.write(to: file, options: .atomic)
      }
    }
  }
}
