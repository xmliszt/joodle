import Foundation
import SwiftData
import UIKit
import os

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

  /// Only consider links this write removed. Other photos can be waiting for their days to sync.
  static func deleteUnlinked(
    _ drawings: [Data], in context: ModelContext, imports: PhotoImports
  ) throws -> Set<UUID> {
    let links = drawings.compactMap { try? Reference.read($0) }
      .filter { $0.role.flatMap(PhotoLink.Role.init(rawValue:)) != nil }
    let ids = Set(links.map(\.photoID))
    guard imports.current != nil else { return ids }
    var candidates = [UUID: [DoodlePhoto]]()
    for id in ids {
      let matches = try rows(for: id, in: context)
      if !matches.isEmpty { candidates[id] = matches }
    }
    _ = try deleteUnlinked(candidates, in: context)
    return ids
  }

  static func deleteUnlinked(
    _ rows: [UUID: [DoodlePhoto]], in reader: ModelContext,
    time: PhotoCleanupTime = PhotoCleanupTime()
  ) throws -> Bool {
    guard !rows.isEmpty else { return true }
    var candidates = rows
    let days = try time.perform { try reader.fetch(FetchDescriptor<DayEntry>()) }
    for day in days {
      let drawings = try time.perform { () -> [Data]? in
        if day.isDeleted { return [] }
        return day.canEditDoodles ? day.drawingBytes : nil
      }
      guard let drawings else { return false }
      for drawing in drawings where !drawing.isEmpty {
        do {
          if let link = try Reference.read(drawing) {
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

  @MainActor
  static func deleteUnlinkedInBackground(
    _ drawing: Data, keeping replacement: Data?, in container: ModelContainer, traces: TracedPhotoDeletion? = nil,
    backgroundTime: BackgroundTime = { backgroundTime(named: "DeleteReplacedPhoto", expired: $0) }
  ) {
    guard let old = try? Reference.read(drawing), old.role.flatMap(PhotoLink.Role.init(rawValue:)) != nil else { return }
    let next: Reference?
    do { next = try replacement.flatMap { try Reference.read($0) } } catch { return }
    guard next?.photoID != old.photoID else { return }
    let preferences = traces?.preferences ?? .shared
    preferences.rememberRemoval([old.photoID])
    let imports = preferences.photoImports
    guard next == nil, let revision = imports.current else { return }
    let expired = OSAllocatedUnfairLock(initialState: false)
    guard let end = backgroundTime({ expired.withLock { $0 = true } }) else { return }
    deletionQueue.async {
      defer { end() }
      let writer = ModelContext(container)
      writer.autosaveEnabled = false
      do {
        _ = try deleteUnlinked([drawing], in: writer, imports: imports)
        // iOS ends an app that it suspends while the shared store is locked.
        if !expired.withLock({ $0 }) { _ = try imports.commit(writer, revision: revision) }
      } catch {
        NSLog("Photo deletion failed: %@", error.localizedDescription)
      }
    }
  }

  @discardableResult
  static func deleteEntries(
    _ entries: [DayEntry], in context: ModelContext, imports: PhotoImports = UserPreferences.shared.photoImports
  ) throws -> Set<UUID> {
    let removed = entries.flatMap(\.doodles).map(\.drawingData)
    entries.forEach(context.delete)
    return try deleteUnlinked(removed, in: context, imports: imports)
  }
}
