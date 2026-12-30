import Foundation
import ImageIO
import SwiftData

private extension Data {
  var mayContainPhoto: Bool {
    (count >= 4 && prefix(4).contains(0)) || range(of: Data(#""photo""#.utf8)) != nil || contains(0x5c)
  }
}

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
        guard bytes.mayContainPhoto else { return bytes }
        let paths = try JSONDecoder().decode([PathData].self, from: bytes)
        guard paths.contains(where: { !$0.points.isEmpty }) else { throw CocoaError(.fileReadCorruptFile) }
        let link = paths.first?.photo
        let keepFirst = link.map { $0.isValid && $0.role == .kept && !missing.contains($0.photoID) } ?? false
        if let link, keepFirst {
          ids.insert(link.photoID)
          if paths.count == 1 { return bytes }
        }
        // An unrecognized photo decodes as nil. Remove its key from the backup too.
        guard var strokes = try JSONSerialization.jsonObject(with: bytes) as? [[String: Any]] else {
          throw CocoaError(.fileReadCorruptFile)
        }
        var changed = false
        for index in strokes.indices.dropFirst(keepFirst ? 1 : 0) {
          if strokes[index].removeValue(forKey: "photo") != nil { changed = true }
        }
        return changed ? try JSONSerialization.data(withJSONObject: strokes) : bytes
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

  /// Read all references before removing anything. An iCloud placeholder may name a photo.
  func prune(prefix: String, now: Date) throws {
    let fm = FileManager.default
    let urls = try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey])
    guard !urls.contains(where: { $0.lastPathComponent.hasSuffix(".json.icloud") }) else { return }
    let backups = urls.filter { $0.pathExtension == "json" }
    var byFile = [URL: Set<UUID>]()
    for backup in backups {
      byFile[backup] = try autoreleasepool { try references(in: backup) }
    }

    let dated = try backups.filter { $0.lastPathComponent.hasPrefix(prefix) }.map {
      ($0, try $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate ?? .distantPast)
    }
    for (url, _) in dated.sorted(by: { $0.1 > $1.1 }).dropFirst(BackupManager.maxRetainedBackups) {
      try fm.removeItem(at: url)
      byFile.removeValue(forKey: url)
    }

    let referenced = Set(byFile.values.joined())
    let cutoff = now.addingTimeInterval(-30 * 24 * 60 * 60)
    let keys: Set<URLResourceKey> = [.isRegularFileKey, .contentModificationDateKey]
    for file in try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys)) {
      guard file.pathExtension == "jpg", let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent),
            !referenced.contains(id) else { continue }
      let info = try file.resourceValues(forKeys: keys)
      if info.isRegularFile == true, let date = info.contentModificationDate, date < cutoff {
        try fm.removeItem(at: file)
      }
    }
  }

  private func references(in url: URL) throws -> Set<UUID> {
    struct Reference: Decodable { let photoID: UUID }
    struct Stroke: Decodable { let photo: Reference? }
    let status = try url.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey])
    guard status.ubiquitousItemDownloadingStatus != .notDownloaded else { throw CocoaError(.fileReadNoSuchFile) }
    let decoder = JSONDecoder()
    let entries = try decoder.decode([DayEntryDTO].self, from: Data(contentsOf: url, options: .mappedIfSafe))
    var ids = Set<UUID>()
    for var entry in entries {
      try entry.updateDrawings { bytes in
        if bytes.range(of: Data(#""photo""#.utf8)) != nil,
           let id = try decoder.decode([Stroke].self, from: bytes).first?.photo?.photoID {
          ids.insert(id)
        }
        return bytes
      }
    }
    return ids
  }

  enum Source {
    case local
    case file(Data, replacing: PersistentIdentifier?)
  }

  func source(for id: UUID, in context: ModelContext) throws -> Source? {
    let rows = try Self.rows(for: id, in: context)
    if let row = rows.first {
      guard rows.count == 1, row.role == "kept" else { return nil }
      if let bytes = row.imageData, Self.isImage(bytes) { return .local }
    }
    guard let bytes = try? Self.read(url(for: id)), Self.isImage(bytes) else { return nil }
    return .file(bytes, replacing: rows.first?.persistentModelID)
  }

  static func read(
    _ url: URL,
    status: (URL) throws -> URLUbiquitousItemDownloadingStatus? = {
      try $0.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]).ubiquitousItemDownloadingStatus
    },
    download: (URL) throws -> Void = FileManager.default.startDownloadingUbiquitousItem(at:)
  ) throws -> Data {
    guard let state = try status(url) else { return try Data(contentsOf: url, options: .alwaysMapped) }
    if state != .current { try download(url) }
    // Requesting a download returns immediately. A coordinated read waits for the bytes.
    var error: NSError?
    var result: Result<Data, Error> = .failure(CocoaError(.fileReadUnknown))
    NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &error) { local in
      result = Result { try Data(contentsOf: local, options: .alwaysMapped) }
    }
    if let error { throw error }
    return try result.get()
  }
}
