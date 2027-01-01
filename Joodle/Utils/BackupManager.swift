import Foundation
import SwiftData
import UIKit
import os

/// Serializes DayEntry and DayMood objects to JSON and writes them to the iCloud Drive
/// ubiquity container. Shared by the manual "Save to iCloud Drive" action and
/// the BGProcessingTask scheduler.
final class BackupManager {
  static let shared = BackupManager()

  private init() {}

  @MainActor
  static func withBackgroundTime<T: Sendable>(
    _ name: String, backgroundTime: DoodlePhoto.BackgroundTime? = nil,
    operation: @escaping @Sendable () async throws -> T
  ) async throws -> T {
    let begin = backgroundTime ?? { DoodlePhoto.backgroundTime(named: name, expired: $0) }
    let work = Task {
      try Task.checkCancellation()
      return try await perform(operation)
    }
    guard let end = begin({ work.cancel() }) else {
      work.cancel()
      throw CancellationError()
    }
    defer { end() }
    do {
      return try await work.value
    } catch where work.isCancelled {
      throw CancellationError()
    }
  }

  @MainActor
  static func runInteractive<T: Sendable>(
    _ name: String, backgroundTime: DoodlePhoto.BackgroundTime? = nil,
    isActive: @MainActor () -> Bool = { UIApplication.shared.applicationState == .active },
    operation: @escaping @Sendable () async throws -> T
  ) async throws -> T {
    while true {
      do {
        return try await withBackgroundTime(name, backgroundTime: backgroundTime, operation: operation)
      } catch is CancellationError {
        repeat { try await Task.sleep(for: .milliseconds(200)) } while !isActive()
      }
    }
  }

  @TaskLocal private static var pending: OSAllocatedUnfairLock<NSFileCoordinator?>?

  @concurrent
  static func perform<T: Sendable>(_ operation: @Sendable () async throws -> T) async throws -> T {
    // NSFileCoordinator permits only cancel() from another thread.
    let current = OSAllocatedUnfairLock<NSFileCoordinator?>(uncheckedState: nil)
    return try await withTaskCancellationHandler {
      try await $pending.withValue(current) { try await operation() }
    } onCancel: {
      current.withLockUnchecked { $0?.cancel() }
    }
  }

  // Task cancellation alone cannot wake a coordinated read waiting for iCloud.
  static func fileCoordinator(_ coordinator: NSFileCoordinator = NSFileCoordinator()) throws -> NSFileCoordinator {
    pending?.withLockUnchecked { $0 = coordinator }
    try Task.checkCancellation()
    return coordinator
  }

  private let publishing = NSLock()
  private let activityLock = NSLock()
  private var writing = Set<URL>()

  enum BackupError: Error {
    case ubiquityUnavailable
  }

  struct BackupFile: Identifiable, Hashable {
    let url: URL
    let createdAt: Date
    let sizeBytes: Int64
    var id: URL { url }
  }

  struct WriteResult {
    let url: URL
    let entryCount: Int
    let missingPhotoCount: Int
  }

  struct RestoreResult: Equatable {
    let entryCount: Int
    /// If `true`, the backup has moods but no doodles and no notes.
    let hasOnlyMoods: Bool
  }

  static let ubiquityContainerIdentifier = "iCloud.dev.liyuxuan.joodle"
  static let backupsFolderName = "JoodleBackups"
  static let backupFilePrefix = "Joodle_Data_Backup_"
  /// For a backup without doodles and notes. Versions without moods replace the
  /// whole journal with any file they list, so this must not start with
  /// `backupFilePrefix`.
  static let moodsOnlyBackupFilePrefix = "Joodle_Moods_Backup_"
  static let maxRetainedBackups = 7

  /// Return the backup file's rows, each with the mood of its date. A day with
  /// only a mood becomes a row without content, because versions without moods
  /// can read only this array.
  func serializeEntries(_ entries: [DayEntry], moods: [DayMood]) throws -> Data {
    try JSONEncoder().encode(backupDrawings(entries, moods: moods).rows)
  }

  private func backupDrawings(_ entries: [DayEntry], moods: [DayMood]) throws -> BackupDrawings {
    let moodsByDate = DayMood.newestByDate(moods)
    let entryDates = Set(entries.map { calendarDate(of: $0).dateString })
    let moodOnlyDays = moodsByDate.keys.sorted()
      .filter { !entryDates.contains($0) }
      .compactMap { CalendarDate(dateString: $0) }
      .map { DayEntry(body: "", calendarDate: $0) }
    let dtos = (entries + moodOnlyDays).map { entry in
      let mood = moodsByDate[calendarDate(of: entry).dateString]
      return DayEntryDTO(
        body: entry.body,
        createdAt: entry.createdAt,
        dateString: entry.dateString.isEmpty ? nil : entry.dateString,
        drawingData: entry.drawingData,
        drawingThumbnail20: entry.drawingThumbnail20,
        drawingThumbnail200: entry.drawingThumbnail200,
        extraDoodlesData: entry.extraDoodlesData,
        mood: mood?.moodRawValue,
        moodUpdatedAt: mood?.updatedAt
      )
    }
    return try BackupDrawings(dtos)
  }

  private func calendarDate(of entry: DayEntry) -> CalendarDate {
    entry.calendarDate ?? CalendarDate.from(entry.createdAt)
  }

  /// Return the backups directory without creating it for cleanup alone.
  func iCloudBackupsDirectory(create: Bool = true) throws -> URL {
    let fm = FileManager.default
    guard let ubiq = fm.url(forUbiquityContainerIdentifier: Self.ubiquityContainerIdentifier) else {
      throw BackupError.ubiquityUnavailable
    }
    let dir = ubiq
      .appendingPathComponent("Documents", isDirectory: true)
      .appendingPathComponent(Self.backupsFolderName, isDirectory: true)
    try Task.checkCancellation()
    if create { try fm.createDirectory(at: dir, withIntermediateDirectories: true) }
    return dir
  }

  /// Writes a backup of the newest entries as soon as no other backup to `directory` is running.
  func writeNextBackup(of container: ModelContainer, to directory: URL) async throws -> WriteResult {
    while true {
      let context = ModelContext(container)
      if let backup = try writeBackup(
        context.fetch(FetchDescriptor<DayEntry>()), moods: context.fetch(FetchDescriptor<DayMood>()), to: directory
      ) { return backup }
      try await Task.sleep(for: .milliseconds(200))
    }
  }

  /// Writes a backup. Returns `nil`, before it reads the entries, if one is already running.
  func writeBackup(
    _ entries: @autoclosure () throws -> [DayEntry], moods: @autoclosure () throws -> [DayMood],
    to directory: URL, now: Date = Date()
  ) throws -> WriteResult? {
    try withBackup(in: directory) {
      try Task.checkCancellation()
      let entries = try entries()
      try Task.checkCancellation()
      let moods = try moods()
      let drawings = try backupDrawings(entries, moods: moods)
      let photos = BackupPhotoFiles(directory: directory)
      let data = try JSONEncoder().encode(drawings.rows)
      let prefix = entries.allSatisfy(\.isEmpty) ? Self.moodsOnlyBackupFilePrefix : Self.backupFilePrefix
      let dest = directory.appendingPathComponent("\(prefix)\(Int(now.timeIntervalSince1970)).json")
      return try publishing.withLock {
        try Self.requireDirectory(directory)
        let missing = try photos.write(drawings.photoIDs, from: entries.first?.modelContext?.container, now: now)
        try Task.checkCancellation()
        try data.write(to: dest, options: .atomic)
        try? photos.prune(prefix: prefix, now: now, keeping: drawings.photoIDs)
        return WriteResult(url: dest, entryCount: entries.count, missingPhotoCount: missing)
      }
    }
  }

  /// Runs `write`, or returns `nil` if a backup to the same folder is already running.
  func withBackup<T>(in directory: URL, _ write: () throws -> T) rethrows -> T? {
    guard activityLock.withLock({ writing.insert(directory).inserted }) else { return nil }
    defer { _ = activityLock.withLock { writing.remove(directory) } }
    return try write()
  }

  /// Lists existing iCloud Drive backups, newest first.
  func listICloudBackups() throws -> [BackupFile] {
    try listBackups(in: iCloudBackupsDirectory())
  }

  static func offers(_ name: String) -> Bool {
    name.hasPrefix(backupFilePrefix) || name.hasPrefix(moodsOnlyBackupFilePrefix)
  }

  static func requireDirectory(_ url: URL) throws {
    let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
    guard attributes[.type] as? FileAttributeType == .typeDirectory else { throw CocoaError(.fileReadUnknown) }
  }

  static func isRegularFile(_ url: URL) throws -> Bool {
    try FileManager.default.attributesOfItem(atPath: url.path)[.type] as? FileAttributeType == .typeRegular
  }

  func listBackups(in directory: URL) throws -> [BackupFile] {
    try Self.requireDirectory(directory)
    let fm = FileManager.default
    let urls = try fm.contentsOfDirectory(
      at: directory,
      includingPropertiesForKeys: [.contentModificationDateKey, .fileSizeKey],
      options: [.skipsHiddenFiles]
    )
    return try urls
      .filter { url in try Self.offers(url.lastPathComponent) && Self.isRegularFile(url) }
      .compactMap { url -> BackupFile? in
        let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        let mtime = values?.contentModificationDate ?? .distantPast
        let size = Int64(values?.fileSize ?? 0)
        return BackupFile(url: url, createdAt: mtime, sizeBytes: size)
      }
      .sorted { $0.createdAt > $1.createdAt }
  }

  func cleanPhotos(in directory: URL, now: Date) throws {
    try publishing.withLock { try BackupPhotoFiles(directory: directory).prune(now: now) }
  }

  func deleteBackup(at url: URL) throws {
    // Never recurse into a directory, even if Files replaces the item after the check.
    try Self.requireDirectory(url.deletingLastPathComponent())
    guard try Self.isRegularFile(url) else { throw CocoaError(.fileWriteUnknown) }
    try Task.checkCancellation()
    guard unlink(url.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
  }

  struct RestorePlan {
    fileprivate let drawings: BackupDrawings
    fileprivate let photos: BackupPhotoFiles
    fileprivate let rowBytes: Int
    let missingPhotoCount: Int
    let cloudPhotoCount: Int
  }

  func prepareRestore(
    from url: URL, into container: ModelContainer,
    photoStatus: (URL) throws -> URLUbiquitousItemDownloadingStatus? = BackupPhotoFiles.downloadStatus,
    download: (URL) throws -> Void = FileManager.default.startDownloadingUbiquitousItem(at:)
  ) throws -> RestorePlan {
    try Task.checkCancellation()
    DoodlePhoto.finishDeletions()
    try Task.checkCancellation()
    let data = try BackupPhotoFiles.read(url)
    let rows = try JSONDecoder().decode([DayEntryDTO].self, from: data)
    let photos = BackupPhotoFiles(directory: url.deletingLastPathComponent())
    let drawings = try BackupDrawings(rows)
    try photos.requestDownloads(for: drawings.photoIDs, in: container, status: photoStatus, download: download)
    var inCloud = 0
    let unavailable = try drawings.photoIDs.filter { id in
      try Task.checkCancellation()
      return try autoreleasepool {
        switch try photos.source(for: id, in: ModelContext(container), status: photoStatus) {
        case .local, .file: return false
        case .inCloud: inCloud += 1
        case nil: break
        }
        return true
      }
    }
    let ready = unavailable.isEmpty ? drawings : try BackupDrawings(drawings.rows, excluding: unavailable)
    return RestorePlan(drawings: ready, photos: photos, rowBytes: data.count,
                       missingPhotoCount: unavailable.count - inCloud, cloudPhotoCount: inCloud)
  }

  /// Apply the confirmed backup, checking again in case a photo disappeared during confirmation.
  func restoreBackup(
    _ plan: RestorePlan, into container: ModelContainer, preferences: UserPreferences = .shared,
    freeSpace: (URL) throws -> Int? = DoodlePhoto.freeSpace,
    commit: (ModelContext) throws -> Void = { try $0.save() }
  ) throws -> RestoreResult {
    try DoodlePhoto.reservePhotos(in: container)
    defer { DoodlePhoto.releasePhotos(in: container) }
    try Task.checkCancellation()
    DoodlePhoto.finishDeletions()
    try Task.checkCancellation()
    try plan.photos.requestDownloads(for: plan.drawings.photoIDs, in: container)
    var stagedBytes = plan.rowBytes
    try DoodlePhoto.requireSpace(for: stagedBytes, in: container, freeSpace: freeSpace)
    let dtos = plan.drawings.rows
    let entries = try dtos.map { dto in
      try Task.checkCancellation()
      let entry = DayEntry(body: dto.body, calendarDate: calendarDate(of: dto), drawingData: dto.drawingData)
      entry.drawingThumbnail20 = dto.drawingThumbnail20
      entry.drawingThumbnail200 = dto.drawingThumbnail200
      entry.extraDoodlesData = dto.extraDoodlesData
      return entry
    }.filter { !$0.isEmpty }

    let context = ModelContext(container)
    context.autosaveEnabled = false
    let revision = preferences.photoImports.current
    var removed = Set<UUID>()
    if !entries.isEmpty {
      let replaced = try context.fetch(FetchDescriptor<DayEntry>())
      for entry in entries {
        try Task.checkCancellation()
        context.insert(entry)
      }
      try Task.checkCancellation()
      removed = try DoodlePhoto.deleteEntries(replaced, in: context, deletePhotos: revision != nil)
    }

    try Task.checkCancellation()
    var moodsByDate = DayMood.newestByDate(try context.fetch(FetchDescriptor<DayMood>()))
    for dto in dtos {
      try Task.checkCancellation()
      let calendarDate = calendarDate(of: dto)
      guard let moodRawValue = dto.mood, let updatedAt = dto.moodUpdatedAt else { continue }
      let backedUp = DayMood(calendarDate: calendarDate, moodRawValue: moodRawValue, updatedAt: updatedAt)
      if let current = moodsByDate[calendarDate.dateString] {
        guard backedUp.replaces(current) else { continue }
        current.moodRawValue = moodRawValue
        current.updatedAt = updatedAt
      } else {
        context.insert(backedUp)
        moodsByDate[calendarDate.dateString] = backedUp
      }
    }

    var localPhotos = Set<PersistentIdentifier>()
    for id in plan.drawings.photoIDs {
      try Task.checkCancellation()
      try autoreleasepool {
        switch try plan.photos.source(for: id, in: ModelContext(container)) {
        case .local(let identifier): localPhotos.insert(identifier)
        case .file(let bytes, let damaged):
          stagedBytes += bytes.count
          try DoodlePhoto.requireSpace(for: stagedBytes, in: container, freeSpace: freeSpace)
          try Task.checkCancellation()
          for identifier in damaged {
            if let row = context.model(for: identifier) as? DoodlePhoto { context.delete(row) }
          }
          context.insert(DoodlePhoto(photoID: id, imageData: bytes, createdAt: .now, role: "kept"))
        case .inCloud, nil: throw CocoaError(.fileReadNoSuchFile)
        }
      }
    }
    if !localPhotos.isEmpty {
      try Task.checkCancellation()
      let remaining = try ModelContext(container).fetchIdentifiers(FetchDescriptor<DoodlePhoto>())
      guard localPhotos.isSubset(of: remaining) else { throw CocoaError(.fileReadNoSuchFile) }
    }
    try Task.checkCancellation()
    if let revision, !removed.isEmpty {
      guard try preferences.photoImports.commit(context, revision: revision, save: commit) else { throw CancellationError() }
    } else {
      try commit(context)
    }
    preferences.rememberRemoval(removed)
    return RestoreResult(
      entryCount: entries.count, hasOnlyMoods: entries.isEmpty && dtos.contains { $0.mood != nil })
  }

  private func calendarDate(of dto: DayEntryDTO) -> CalendarDate {
    dto.dateString.flatMap { CalendarDate(dateString: $0) } ?? CalendarDate.from(dto.createdAt)
  }
}
