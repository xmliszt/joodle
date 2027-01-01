import Foundation
import ImageIO
import SwiftData

private extension Data {
  var mayContainPhoto: Bool {
    range(of: Data(#""photo""#.utf8)) != nil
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
    if changed {
      let encoder = JSONEncoder()
      encoder.outputFormatting = .sortedKeys
      self.extraDoodlesData = try encoder.encode(extras)
    }
  }
}

struct BackupDrawings {
  let rows: [DayEntryDTO]
  let photoIDs: Set<UUID>

  init(_ entries: [DayEntryDTO], excluding missing: Set<UUID> = []) throws {
    var ids = Set<UUID>()
    var rows = entries
    for index in rows.indices {
      try Task.checkCancellation()
      try rows[index].updateDrawings(keepUnreadableExtras: true) { bytes in
        // One damaged drawing must not stop the other days.
        guard bytes.mayContainPhoto,
              var strokes = try? JSONSerialization.jsonObject(with: bytes) as? [[String: Any]],
              let photo = strokes.first?["photo"] as? [String: Any],
              strokes.contains(where: { ($0["points"] as? [Any])?.isEmpty == false }) else { return bytes }
        if photo["role"] as? String != "traced" {
          guard let id = (photo["photoID"] as? String).flatMap(UUID.init(uuidString:)) else { return bytes }
          if !missing.contains(id) {
            ids.insert(id)
            return bytes
          }
        }
        strokes[0].removeValue(forKey: "photo")
        return try JSONSerialization.data(withJSONObject: strokes, options: .sortedKeys)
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
  func write(
    _ ids: Set<UUID>, from container: ModelContainer?, now: Date = .now,
    status: (URL) throws -> URLUbiquitousItemDownloadingStatus? = downloadStatus
  ) throws -> Int {
    var missing = 0
    for id in ids {
      try Task.checkCancellation()
      do {
        try autoreleasepool { try writePhoto(id, from: container, now: now, status: status) }
      } catch {
        missing += 1
      }
    }
    return missing
  }

  private func writePhoto(
    _ id: UUID, from container: ModelContainer?, now: Date, status: (URL) throws -> URLUbiquitousItemDownloadingStatus?
  ) throws {
    let fm = FileManager.default
    let file = url(for: id)
    if fm.fileExists(atPath: folder.path) { try BackupManager.requireDirectory(folder) }
    if fm.fileExists(atPath: file.path) {
      if let state = try status(file), state != .current { return }
      let info = try file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
      if let size = info.fileSize, size > 0 {
        if let date = info.contentModificationDate, date <= now.addingTimeInterval(-Self.gracePeriod / 2) {
          try Task.checkCancellation()
          try fm.setAttributes([.modificationDate: now], ofItemAtPath: file.path)
        }
        return
      }
    }
    try Task.checkCancellation()
    if hasPlaceholder(for: file) { return }
    guard let container else { throw CocoaError(.fileReadNoSuchFile) }
    let rows = try DoodlePhoto.rows(for: id, in: ModelContext(container))
    guard let bytes = DoodlePhoto.image(in: rows, role: .kept)?.data else { throw CocoaError(.fileReadCorruptFile) }
    try Task.checkCancellation()
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    try Task.checkCancellation()
    try bytes.write(to: file, options: .atomic)
  }

  static func downloadStatus(_ url: URL) throws -> URLUbiquitousItemDownloadingStatus? {
    var current = url
    current.removeCachedResourceValue(forKey: .ubiquitousItemDownloadingStatusKey)
    return try current.resourceValues(forKeys: [.ubiquitousItemDownloadingStatusKey]).ubiquitousItemDownloadingStatus
  }

  private struct BackupVersion: Equatable {
    let modified: Date
    let fileNumber: UInt64
  }

  private func backupVersions(
    status: (URL) throws -> URLUbiquitousItemDownloadingStatus?
  ) throws -> [URL: BackupVersion] {
    let urls = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey])
    var versions = [URL: BackupVersion]()
    for url in urls {
      try Task.checkCancellation()
      guard url.pathExtension == "json" || url.pathExtension == "icloud"
              || BackupManager.offers(url.lastPathComponent) else { continue }
      let info = try FileManager.default.attributesOfItem(atPath: url.path)
      guard info[.type] as? FileAttributeType == .typeRegular else { continue }
      guard url.pathExtension != "icloud" else { throw CocoaError(.fileReadNoSuchFile) }
      guard let modified = info[.modificationDate] as? Date, let number = info[.systemFileNumber] as? UInt64 else {
        throw CocoaError(.fileReadUnknown)
      }
      if let state = try status(url), state != .current { throw CocoaError(.fileReadNoSuchFile) }
      versions[url] = BackupVersion(modified: modified, fileNumber: number)
    }
    return versions
  }

  func prune(
    prefix: String? = nil, now: Date, keeping: Set<UUID> = [],
    status: (URL) throws -> URLUbiquitousItemDownloadingStatus? = downloadStatus
  ) throws {
    try Task.checkCancellation()
    try BackupManager.requireDirectory(directory)
    if let prefix {
      try coordinate { local in
        let backups = try BackupManager.shared.listBackups(in: local.directory).filter { backup in
          let stem = backup.url.deletingPathExtension().lastPathComponent
          guard let seconds = Int(stem.dropFirst(prefix.count)), seconds >= 0 else { return false }
          return backup.url.lastPathComponent == "\(prefix)\(seconds).json"
        }
        for backup in backups.dropFirst(BackupManager.maxRetainedBackups) {
          try Task.checkCancellation()
          try? BackupManager.shared.deleteBackup(at: backup.url)
        }
      }
    }

    let fm = FileManager.default
    let key = "unreferencedBackupPhotos." + directory.path
    let defaults = UserDefaults.standard
    let previous = defaults.dictionary(forKey: key) as? [String: Date] ?? [:]
    // An incomplete scan cannot establish that a photo stayed unreferenced.
    try Task.checkCancellation()
    defaults.removeObject(forKey: key)
    guard fm.fileExists(atPath: folder.path) else { return }
    try BackupManager.requireDirectory(folder)
    let keys: Set<URLResourceKey> = [.isRegularFileKey, .contentModificationDateKey]
    var candidates: [(id: UUID, modified: Date)] = []
    for file in try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys)) {
      try Task.checkCancellation()
      guard let id = UUID(uuidString: file.deletingPathExtension().lastPathComponent),
            file.lastPathComponent == id.uuidString + ".jpg", !keeping.contains(id) else { continue }
      let info = try file.resourceValues(forKeys: keys)
      if info.isRegularFile == true, let date = info.contentModificationDate {
        candidates.append((id, date))
      }
    }
    guard !candidates.isEmpty else { return }

    let versions = try backupVersions(status: status)
    var referenced = Set<UUID>()
    for backup in versions.keys {
      try Task.checkCancellation()
      referenced.formUnion(try autoreleasepool { try references(in: backup) })
    }
    try coordinate { local in
      guard try versions == local.backupVersions(status: status) else { throw CocoaError(.fileReadUnknown) }
      var unreferenced = [String: Date]()
      for file in candidates where !referenced.contains(file.id) {
        try Task.checkCancellation()
        let id = file.id.uuidString
        let since = max(previous[id] ?? now, file.modified)
        if now.timeIntervalSince(since) > Self.gracePeriod {
          let url = local.url(for: file.id)
          guard try url.resourceValues(forKeys: keys).contentModificationDate == file.modified else { continue }
          try BackupManager.shared.deleteBackup(at: url)
        } else {
          unreferenced[id] = since
        }
      }
      try Task.checkCancellation()
      defaults.set(unreferenced, forKey: key)
    }
  }

  private func coordinate(_ action: (BackupPhotoFiles) throws -> Void) throws {
    try Task.checkCancellation()
    var error: NSError?
    var result: Result<Void, Error> = .failure(CocoaError(.fileWriteUnknown))
    try BackupManager.fileCoordinator().coordinate(writingItemAt: directory, options: .forMerging, error: &error) { local in
      result = Result {
        try Task.checkCancellation()
        try action(BackupPhotoFiles(directory: local))
      }
    }
    if let error { throw error }
    try result.get()
  }

  private func references(in url: URL) throws -> Set<UUID> {
    let decoder = JSONDecoder()
    let entries = try decoder.decode([DayEntryDTO].self, from: Data(contentsOf: url, options: .mappedIfSafe))
    var ids = Set<UUID>()
    for var entry in entries {
      try Task.checkCancellation()
      try entry.updateDrawings { bytes in
        if bytes.mayContainPhoto, let id = try DoodlePhoto.Reference.read(bytes)?.photoID {
          ids.insert(id)
        }
        return bytes
      }
    }
    return ids
  }

  private func hasPlaceholder(for file: URL) -> Bool {
    let placeholder = folder.appendingPathComponent(".\(file.lastPathComponent).icloud")
    return FileManager.default.fileExists(atPath: placeholder.path)
  }

  enum Source {
    case inCloud
    case local(PersistentIdentifier)
    case file(Data, replacing: [PersistentIdentifier])
  }

  func requestDownloads(
    for ids: Set<UUID>, in container: ModelContainer,
    status: (URL) throws -> URLUbiquitousItemDownloadingStatus? = downloadStatus,
    download: (URL) throws -> Void = FileManager.default.startDownloadingUbiquitousItem(at:)
  ) throws {
    for id in ids {
      try Task.checkCancellation()
      let file = url(for: id)
      let evicted = (try? status(file)).map { $0 != .current } ?? hasPlaceholder(for: file)
      guard evicted else { continue }
      try autoreleasepool {
        let rows = try DoodlePhoto.rows(for: id, in: ModelContext(container))
        guard DoodlePhoto.image(in: rows, role: .kept) == nil else { return }
        try Task.checkCancellation()
        try? download(file)
      }
    }
  }

  func source(
    for id: UUID, in context: ModelContext,
    status: (URL) throws -> URLUbiquitousItemDownloadingStatus? = downloadStatus
  ) throws -> Source? {
    try Task.checkCancellation()
    let rows = try DoodlePhoto.rows(for: id, in: context)
    if let image = DoodlePhoto.image(in: rows, role: .kept) { return .local(image.id) }
    let damaged = rows.filter { $0.role == "kept" }.map(\.persistentModelID)
    let file = url(for: id)
    if !FileManager.default.fileExists(atPath: file.path), hasPlaceholder(for: file) {
      return .inCloud
    }
    do {
      let bytes = try Self.read(file, validateImage: true, status: status, download: { _ in })
      return .file(bytes, replacing: damaged)
    } catch let error as CocoaError where error.code == .fileReadCorruptFile {
      return nil
    } catch {
      try Task.checkCancellation()
      return (try? status(file)) != nil ? .inCloud : nil
    }
  }

  static func read(
    _ url: URL,
    validateImage: Bool = false,
    status: (URL) throws -> URLUbiquitousItemDownloadingStatus? = downloadStatus,
    download: (URL) throws -> Void = FileManager.default.startDownloadingUbiquitousItem(at:)
  ) throws -> Data {
    func load(_ local: URL) throws -> Data {
      guard try BackupManager.isRegularFile(local) else { throw CocoaError(.fileReadCorruptFile) }
      guard validateImage else { return try Data(contentsOf: local, options: .alwaysMapped) }
      // Keep both reads on the same file even if a new version replaces it.
      let file = try FileHandle(forReadingFrom: local)
      defer { try? file.close() }
      let size = try autoreleasepool {
        guard let bytes = try file.readToEnd(),
              let source = CGImageSourceCreateWithData(bytes as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              max(width, height) <= DoodlePhotoJPEG.maximumSide, DoodlePhotoJPEG.isImage(bytes) else {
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
    try Task.checkCancellation()
    if state != .current { try download(url) }
    // Requesting a download returns immediately. A coordinated read waits for the bytes.
    var error: NSError?
    var result: Result<Data, Error> = .failure(CocoaError(.fileReadUnknown))
    try BackupManager.fileCoordinator().coordinate(readingItemAt: url, options: [], error: &error) { local in
      result = Result {
        try Task.checkCancellation()
        guard try status(local) == .current else { throw CocoaError(.fileReadNoSuchFile) }
        return try load(local)
      }
    }
    if let error { throw error }
    return try result.get()
  }
}
