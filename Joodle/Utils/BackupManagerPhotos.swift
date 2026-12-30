import Foundation
import SwiftData

private extension Data {
  var mayContainPhoto: Bool {
    (count >= 4 && prefix(4).contains(0)) || range(of: Data(#""photo""#.utf8)) != nil || contains(0x5c)
  }
}

extension DayEntryDTO {
  mutating func updateDrawings(keepUnreadableExtras: Bool = false, _ transform: (Data) throws -> Data) throws {
    drawingData = try drawingData.map(transform)
    guard let extraDoodlesData, !extraDoodlesData.isEmpty else { return }
    guard var extras = try? JSONDecoder().decode([Doodle].self, from: extraDoodlesData) else {
      if keepUnreadableExtras { return }
      throw CocoaError(.fileReadCorruptFile)
    }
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
      try rows[index].updateDrawings(keepUnreadableExtras: true) { bytes in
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

  private static let gracePeriod: TimeInterval = 30 * 24 * 60 * 60
  private var folder: URL { directory.appendingPathComponent("Photos", isDirectory: true) }

  func url(for id: UUID) -> URL {
    folder.appendingPathComponent(id.uuidString + ".jpg")
  }

  @discardableResult
  func write(_ ids: Set<UUID>, from container: ModelContainer?, now: Date = .now) throws -> Int {
    var missing = 0
    for id in ids {
      try Task.checkCancellation()
      do {
        try autoreleasepool { try writePhoto(id, from: container, now: now) }
      } catch {
        missing += 1
      }
    }
    return missing
  }

  private func writePhoto(_ id: UUID, from container: ModelContainer?, now: Date) throws {
    let fm = FileManager.default
    let file = url(for: id)
    if fm.fileExists(atPath: file.path) {
      let info = try file.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey])
      guard info.isRegularFile == true else { throw CocoaError(.fileWriteFileExists) }
      if try DoodlePhotoJPEG.isImage(Self.read(file)) {
        if let date = info.contentModificationDate, date < now.addingTimeInterval(-Self.gracePeriod) {
          try fm.setAttributes([.modificationDate: now], ofItemAtPath: file.path)
        }
        return
      }
    }
    guard let container else { throw CocoaError(.fileReadNoSuchFile) }
    let rows = try DoodlePhoto.rows(for: id, in: ModelContext(container))
    guard let bytes = DoodlePhoto.image(in: rows, role: .kept)?.data else { throw CocoaError(.fileReadCorruptFile) }
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    try bytes.write(to: file, options: .atomic)
  }

  private static func downloadStatus(_ url: URL) throws -> URLUbiquitousItemDownloadingStatus? {
    var current = url
    current.removeCachedResourceValue(forKey: .ubiquitousItemDownloadingStatusKey)
    return try current.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]).ubiquitousItemDownloadingStatus
  }

  private func backupDates() throws -> [URL: Date] {
    let urls = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey])
    guard !urls.contains(where: { $0.lastPathComponent.hasSuffix(".json.icloud") }) else {
      throw CocoaError(.fileReadNoSuchFile)
    }
    var dates = [URL: Date]()
    for url in urls where url.pathExtension == "json" {
      guard let date = try url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate else {
        throw CocoaError(.fileReadUnknown)
      }
      dates[url] = date
    }
    return dates
  }

  private func referencesByFile(
    status: (URL) throws -> URLUbiquitousItemDownloadingStatus?
  ) throws -> [URL: (date: Date, ids: Set<UUID>)] {
    let dates = try backupDates()
    var byFile = [URL: (date: Date, ids: Set<UUID>)]()
    for (backup, date) in dates {
      if let state = try status(backup), state != .current { throw CocoaError(.fileReadNoSuchFile) }
      let ids = try autoreleasepool { try references(in: backup) }
      byFile[backup] = (date, ids)
    }
    guard try dates == backupDates() else { throw CocoaError(.fileReadUnknown) }
    return byFile
  }

  /// Read all references before removing anything. An iCloud placeholder may name a photo.
  func prune(
    prefix: String, now: Date, status: (URL) throws -> URLUbiquitousItemDownloadingStatus? = downloadStatus
  ) throws {
    var error: NSError?
    var result: Result<Void, Error> = .failure(CocoaError(.fileWriteUnknown))
    NSFileCoordinator().coordinate(writingItemAt: directory, options: .forMerging, error: &error) { local in
      result = Result { try BackupPhotoFiles(directory: local).pruneLocal(prefix: prefix, now: now, status: status) }
    }
    if let error { throw error }
    try result.get()
  }

  private func pruneLocal(
    prefix: String, now: Date, status: (URL) throws -> URLUbiquitousItemDownloadingStatus?
  ) throws {
    let fm = FileManager.default
    var byFile = try referencesByFile(status: status)
    let dated = byFile.filter { $0.key.lastPathComponent.hasPrefix(prefix) }.sorted { $0.value.date > $1.value.date }
    for (url, _) in dated.dropFirst(BackupManager.maxRetainedBackups) {
      try fm.removeItem(at: url)
      byFile.removeValue(forKey: url)
    }

    guard fm.fileExists(atPath: folder.path) else { return }
    let referenced = Set(byFile.values.flatMap(\.ids))
    let cutoff = now.addingTimeInterval(-Self.gracePeriod)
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
    let decoder = JSONDecoder()
    let entries = try decoder.decode([DayEntryDTO].self, from: Data(contentsOf: url, options: .mappedIfSafe))
    var ids = Set<UUID>()
    for var entry in entries {
      try entry.updateDrawings { bytes in
        if bytes.mayContainPhoto, let id = try DoodlePhoto.Reference.read(bytes)?.photoID {
          ids.insert(id)
        }
        return bytes
      }
    }
    return ids
  }

  enum Source {
    case local(PersistentIdentifier)
    case file(Data, replacing: [PersistentIdentifier])
  }

  func source(for id: UUID, in context: ModelContext) throws -> Source? {
    let rows = try DoodlePhoto.rows(for: id, in: context)
    if let image = DoodlePhoto.image(in: rows, role: .kept) { return .local(image.id) }
    let damaged = rows.filter { $0.role == "kept" }.map(\.persistentModelID)
    guard let bytes = try? Self.read(url(for: id), validateImage: true) else { return nil }
    return .file(bytes, replacing: damaged)
  }

  static func read(
    _ url: URL,
    validateImage: Bool = false,
    status: (URL) throws -> URLUbiquitousItemDownloadingStatus? = downloadStatus,
    download: (URL) throws -> Void = FileManager.default.startDownloadingUbiquitousItem(at:)
  ) throws -> Data {
    func load(_ local: URL) throws -> Data {
      guard validateImage else { return try Data(contentsOf: local, options: .alwaysMapped) }
      // Keep both reads on the same file even if a new version replaces it.
      let file = try FileHandle(forReadingFrom: local)
      defer { try? file.close() }
      let size = try autoreleasepool {
        guard let bytes = try file.readToEnd(), DoodlePhotoJPEG.isImage(bytes) else {
          throw CocoaError(.fileReadCorruptFile)
        }
        return bytes.count
      }
      // SwiftData retains every inserted value until the single save. Leave the pages on disk.
      guard let address = mmap(nil, size, PROT_READ, MAP_PRIVATE, file.fileDescriptor, 0), address != MAP_FAILED else {
        throw CocoaError(.fileReadUnknown)
      }
      return Data(bytesNoCopy: address, count: size, deallocator: .unmap)
    }
    guard let state = try status(url) else { return try load(url) }
    if state != .current { try download(url) }
    // Requesting a download returns immediately. A coordinated read waits for the bytes.
    var error: NSError?
    var result: Result<Data, Error> = .failure(CocoaError(.fileReadUnknown))
    NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &error) { local in
      result = Result {
        guard try status(local) == .current else { throw CocoaError(.fileReadNoSuchFile) }
        return try load(local)
      }
    }
    if let error { throw error }
    return try result.get()
  }
}
