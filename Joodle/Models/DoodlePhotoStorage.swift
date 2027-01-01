import Foundation
import SwiftData
import UIKit

extension DayEntry.DrawingSlot {
  enum PhotoError: Error { case invalidLink, missingImage, staleDrawing }

  var photo: PhotoLink? { data.flatMap(PhotoLink.read) }
  private var rawPhoto: Any? {
    guard let data, let paths = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]],
          let link = paths.first?["photo"], !(link is NSNull) else { return nil }
    return link
  }

  var hasPhotoReference: Bool { rawPhoto != nil }

  func canSaveInBackground(hasLines: Bool) -> Bool {
    hasLines || !hasPhotoReference
  }

  @MainActor
  func deleteDoodle(in container: ModelContainer, traces: TracedPhotoDeletion? = nil) throws {
    do {
      if try save(paths: [], photo: nil, in: container, traces: traces) != nil { return }
    } catch PhotoError.staleDrawing {
      // A sync import may already have removed this doodle.
    }
    let records = try DayEntry.records(on: date, in: container.mainContext)
    if records.contains(where: { $0.doodles.indices.contains(index) }) { throw PhotoError.staleDrawing }
  }

  func preservingUnknownPhoto(in bytes: Data) throws -> Data {
    guard photo == nil, let link = rawPhoto,
          var edited = try JSONSerialization.jsonObject(with: bytes) as? [[String: Any]],
          !edited.isEmpty, edited[0]["photo"] == nil else { return bytes }
    edited[0]["photo"] = link
    return try JSONSerialization.data(withJSONObject: edited)
  }

  /// Save all strokes and the first stroke's photo in one transaction.
  @MainActor
  func save(
    paths: [PathData], photo placement: PhotoLink?, newImage: DoodlePhotoJPEG? = nil,
    in container: ModelContainer, traces: TracedPhotoDeletion? = nil,
    freeSpace: (URL) throws -> Int? = DoodlePhoto.freeSpace,
    commit: (ModelContext) throws -> Void = { try $0.save() }
  ) throws -> Self? {
    let writer = container.mainContext
    if writer.hasChanges { try commit(writer) }
    defer { if writer.hasChanges { writer.rollback() } }
    var strokes = paths.filter { !$0.points.isEmpty }.map { PathData(points: $0.points, isDot: $0.isDot) }
    let conflict = try !strokes.isEmpty && photo != nil && !DayEntry.records(on: date, in: writer).contains(where: matches)
    let target = conflict ? Self(date: date, entry: nil, index: 0) : self
    if !strokes.isEmpty, var link = placement {
      guard link.isValid else { throw PhotoError.invalidLink }
      var pixels = newImage?.data
      if pixels == nil {
        guard let photo, photo.photoID == link.photoID else { throw PhotoError.invalidLink }
        if conflict || link.role != photo.role {
          guard let data, let previous = try DoodlePhoto.resolve(data, in: writer, editing: true) else {
            guard conflict else { throw PhotoError.missingImage }
            return try target.save(JSONEncoder().encode(strokes), in: writer, commit: commit)
          }
          pixels = previous.imageData
        }
      }
      if let pixels {
        try DoodlePhoto.requireSpace(for: pixels.count, in: container, freeSpace: freeSpace)
        link.photoID = UUID()
        let createdAt = link.role == .traced ? (traces ?? UserPreferences.shared.tracedPhotos()).creationDate() : Date.now
        writer.insert(DoodlePhoto(photoID: link.photoID, imageData: pixels, createdAt: createdAt, role: link.role.rawValue))
      }
      strokes[0].photo = link
    }
    let bytes = strokes.isEmpty ? nil : try JSONEncoder().encode(strokes)
    return try target.save(bytes, in: writer, traces: traces, commit: commit)
  }
}

extension DoodlePhoto {
  static func freeSpace(at url: URL) throws -> Int? {
    var volume = url
    volume.removeCachedResourceValue(forKey: .volumeAvailableCapacityKey)
    return try volume.resourceValues(forKeys: [.volumeAvailableCapacityKey]).volumeAvailableCapacity
  }

  static func requireSpace(
    for bytes: Int, in container: ModelContainer, freeSpace: (URL) throws -> Int? = freeSpace
  ) throws {
    guard let store = container.configurations.first, !store.isStoredInMemoryOnly else { return }
    // Core Data can raise an exception while staging external data. Allow for the
    // interim file, the stored copy and the SQLite transaction before inserting.
    guard let available = try freeSpace(store.url), available >= 2 * bytes + 1_048_576 else {
      throw CocoaError(.fileWriteOutOfSpace)
    }
  }

  static func deleteUnlinked(
    _ rows: [UUID: [DoodlePhoto]], in reader: ModelContext,
    time: PhotoCleanupTime, read: (Data) throws -> Reference? = Reference.read
  ) throws -> Bool {
    guard !rows.isEmpty else { return true }
    var candidates = rows
    let days = try time.perform { try reader.fetch(FetchDescriptor<DayEntry>()) }
    for day in days {
      let drawings = try time.perform { day.canEditDoodles ? day.drawingBytes : nil }
      guard let drawings else { return false }
      for drawing in drawings where !drawing.isEmpty {
        do {
          if let link = try read(drawing) {
            candidates[link.photoID] = nil
          }
        } catch { return false }
      }
    }
    for rows in candidates.values {
      try time.perform {
        for row in rows where row.role.flatMap(PhotoLink.Role.init(rawValue:)) != nil { reader.delete(row) }
      }
    }
    return true
  }

  static let deletionQueue = DispatchQueue(label: "dev.liyuxuan.joodle.photo-deletion", qos: .utility)

  /// Wait for explicit deletions before a restore decides which JPEGs it can reuse.
  static func finishDeletions() { deletionQueue.sync {} }

  /// Takes what to do when the time runs out. Returns how to give the time back, or nil if iOS refuses.
  typealias BackgroundTime = @MainActor @Sendable (@escaping @MainActor @Sendable () -> Void) -> (@Sendable () -> Void)?

  /// Ask iOS to keep the app running after it leaves the screen.
  @MainActor
  static func backgroundTime(
    named name: String, expired: @escaping @MainActor @Sendable () -> Void
  ) -> (@Sendable () -> Void)? {
    let app = UIApplication.shared
    let task = app.beginBackgroundTask(withName: name, expirationHandler: expired)
    guard task != .invalid else { return nil }
    return { app.endBackgroundTask(task) }
  }

  private static func photoIDs(in drawings: [Data]) -> Set<UUID> {
    let links = drawings.compactMap { try? Reference.read($0) }
    return Set(links.filter { $0.role.flatMap(PhotoLink.Role.init(rawValue:)) != nil }.map(\.photoID))
  }

  static func deleteEntries(_ entries: [DayEntry], in context: ModelContext) -> Set<UUID> {
    let removed = photoIDs(in: entries.flatMap(\.drawingBytes))
    entries.forEach(context.delete)
    return removed
  }

  private static let removalTime: BackgroundTime = { backgroundTime(named: "DeleteReplacedPhoto", expired: $0) }

  static func deleteUnlinkedInBackground(
    _ ids: Set<UUID>, in container: ModelContainer, preferences: UserPreferences = .shared,
    backgroundTime: BackgroundTime = removalTime
  ) {
    scheduleRemoval(ids, in: container, preferences: preferences, revision: preferences.photoImports.current,
                    backgroundTime: backgroundTime)
  }

  static func deleteUnlinkedInBackground(
    _ drawings: [Data], keeping replacement: Data? = nil, in container: ModelContainer, preferences: UserPreferences = .shared,
    backgroundTime: BackgroundTime = removalTime
  ) {
    let revision = preferences.photoImports.current
    let next: Reference?
    do { next = try replacement.flatMap { try Reference.read($0) } } catch { return }
    let ids = photoIDs(in: drawings).filter { $0 != next?.photoID }
    scheduleRemoval(ids, in: container, preferences: preferences, revision: next == nil ? revision : nil,
                    backgroundTime: backgroundTime)
  }

  /// Check only links this write removed because other photos may still be waiting for their days to sync.
  private static func scheduleRemoval(
    _ ids: Set<UUID>, in container: ModelContainer, preferences: UserPreferences, revision: UUID?,
    backgroundTime: BackgroundTime
  ) {
    guard !ids.isEmpty else { return }
    preferences.rememberRemoval(ids)
    guard let revision else { return }
    let imports = preferences.photoImports
    let time = PhotoCleanupTime()
    let started = Thread.isMainThread ? MainActor.assumeIsolated { time.begin(backgroundTime) }
      : DispatchQueue.main.sync { time.begin(backgroundTime) }
    guard started else { return }
    deletionQueue.async {
      defer { time.finish() }
      guard !photoWriters.withLock({ $0.contains(ObjectIdentifier(container)) }) else { return }
      do {
        let writer = try time.perform { ModelContext(container) }
        writer.autosaveEnabled = false
        var candidates = [UUID: [DoodlePhoto]]()
        for id in ids {
          let matches = try time.perform { try rows(for: id, in: writer) }
          if !matches.isEmpty { candidates[id] = matches }
        }
        _ = try deleteUnlinked(candidates, in: writer, time: time)
        _ = try time.perform { try imports.commit(writer, revision: revision) }
      } catch is CancellationError {
      } catch {
        NSLog("Photo deletion failed: %@", error.localizedDescription)
      }
    }
  }
}
