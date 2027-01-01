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
  @discardableResult
  static func deleteUnlinked(
    _ drawings: [Data], keeping replacement: Data? = nil, in context: ModelContext,
    limitedTo originals: [PersistentIdentifier]? = nil
  ) throws -> Set<UUID> {
    let removed = drawings.compactMap { try? Reference.read($0) }
    guard !removed.isEmpty else { return [] }
    let kept = replacement.flatMap { try? Reference.read($0) }?.photoID
    let links = removed.filter { $0.photoID != kept && $0.role.flatMap(PhotoLink.Role.init(rawValue:)) != nil }
    let ids = Set(links.map(\.photoID))
    let candidates = try Dictionary(uniqueKeysWithValues: ids.map { ($0, try rows(for: $0, in: context)) })
    let missing = Set(candidates.filter { $0.value.isEmpty }.keys)
    guard missing.count != ids.count else { return missing }
    var remaining = Set<UUID>()
    for entry in try context.fetch(FetchDescriptor<DayEntry>()) where !entry.isDeleted {
      guard let extras = entry.editableExtras else { return missing }
      let drawings = [entry.drawingData].compactMap { $0 } + extras.map(\.drawingData)
      for drawing in drawings {
        do {
          if let link = try Reference.read(drawing, searchingFor: ids) { remaining.insert(link.photoID) }
        } catch { return missing }
      }
    }
    for (id, rows) in candidates where !remaining.contains(id) {
      for row in rows where row.role.flatMap(PhotoLink.Role.init(rawValue:)) != nil
        && (originals?.contains(row.persistentModelID) ?? true) {
        context.delete(row)
      }
    }
    return ids.subtracting(remaining)
  }

  static let deletionQueue = DispatchQueue(label: "dev.liyuxuan.joodle.photo-deletion", qos: .utility)

  /// Wait for the photos that saves replaced, so that a restore does not count on one that is about to go.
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

  /// Delete the photo a saved drawing no longer links, unless a day links it by then.
  @MainActor
  static func deleteUnlinkedInBackground(
    _ drawing: Data, keeping replacement: Data?, in container: ModelContainer,
    traces: TracedPhotoDeletion? = nil,
    backgroundTime: BackgroundTime = { backgroundTime(named: "DeleteReplacedPhoto", expired: $0) }
  ) {
    guard let old = try? Reference.read(drawing), old.role.flatMap(PhotoLink.Role.init(rawValue:)) != nil else { return }
    let deletion = traces ?? UserPreferences.shared.tracedPhotos()
    let originals: [PersistentIdentifier]?
    if deletion.isMirrored(container) {
      guard let account = deletion.account() else { return }
      let next: Reference?
      do { next = try replacement.flatMap { try Reference.read($0) } } catch { return }
      // An offline edit or a restored day can still arrive with the old ID.
      deletion.preferences[pendingPhotos: account][old.photoID] =
        next?.photoID == old.photoID ? nil : deletion.creationDate()
      if next != nil { return }
      // A restore can insert another row with the same photo ID while this deletion waits.
      let id = old.photoID.uuidString
      let rows = FetchDescriptor<DoodlePhoto>(predicate: #Predicate { $0.photoID == id })
      guard let present = try? container.mainContext.fetchIdentifiers(rows), !present.isEmpty else { return }
      originals = present
    } else {
      originals = nil
    }
    let expired = OSAllocatedUnfairLock(initialState: false)
    guard let end = backgroundTime({ expired.withLock { $0 = true } }) else { return }
    deletionQueue.async {
      defer { end() }
      let writer = ModelContext(container)
      writer.autosaveEnabled = false
      do {
        try deleteUnlinked([drawing], keeping: replacement, in: writer, limitedTo: originals)
        // iOS ends an app that it suspends while the shared store is locked.
        if writer.hasChanges, !expired.withLock({ $0 }) { try writer.save() }
      } catch {
        NSLog("Photo deletion failed: %@", error.localizedDescription)
      }
    }
  }

  @discardableResult
  static func deleteEntries(_ entries: [DayEntry], in context: ModelContext) throws -> Set<UUID> {
    let removed = entries.flatMap(\.doodles).map(\.drawingData)
    entries.forEach(context.delete)
    return try deleteUnlinked(removed, in: context)
  }
}
