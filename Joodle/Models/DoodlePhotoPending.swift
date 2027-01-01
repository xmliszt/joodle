import Foundation
import SwiftData
import os

struct PendingPhotos: Codable, Equatable {
  var replaced = [UUID: Date]()
  var removed = [UUID: Date]()

  static let month: TimeInterval = 30 * 24 * 60 * 60

  mutating func requestDeletion(now: Date) {
    for id in replaced.keys { removed[id] = now }
    replaced.removeAll()
  }

  func due(now: Date) -> Set<UUID> {
    let old = replaced.filter { now.timeIntervalSince($0.value) >= Self.month }
    return Set(removed.keys).union(old.keys)
  }

  /// A missing row ages out of the list. An existing replacement has no safe automatic deletion date.
  mutating func check(_ ids: Set<UUID>, now: Date, in reader: ModelContext, time: PhotoCleanupTime) throws -> Bool {
    var candidates = [UUID: [DoodlePhoto]]()
    for id in ids {
      let rows = try time.perform { try DoodlePhoto.rows(for: id, in: reader) }
      if let date = removed[id] {
        // Independent restores can send another physical copy with this ID in a later import.
        if now.timeIntervalSince(date) >= Self.month { removed[id] = nil }
        if !rows.isEmpty { candidates[id] = rows }
        replaced[id] = nil
      } else {
        replaced[id] = rows.isEmpty ? nil : now
      }
    }
    guard !candidates.isEmpty else { return true }
    let days = try time.perform { try reader.fetch(FetchDescriptor<DayEntry>()) }
    for day in days {
      let drawings = try time.perform { day.canEditDoodles ? day.drawingBytes : nil }
      guard let drawings else { return false }
      for drawing in drawings {
        do {
          if let link = try DoodlePhoto.Reference.read(drawing) {
            candidates[link.photoID] = nil
            removed[link.photoID] = nil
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
}

extension TracedPhotoDeletion {
  @MainActor
  func rememberRemoval(_ ids: Set<UUID>, in container: ModelContainer) {
    guard isMirrored(container), let account = account() else { return }
    var pending = preferences[pendingPhotos: account]
    for id in ids { pending.removed[id] = .now }
    preferences[pendingPhotos: account] = pending
  }

  func checkPending(
    _ snapshot: PendingPhotos, ids: Set<UUID>, account: String, importID: UUID,
    now: Date, in container: ModelContainer, time: PhotoCleanupTime,
    deleteAll: ((ModelContext) throws -> Void)? = nil
  ) async throws {
    let changed = OSAllocatedUnfairLock(initialState: false)
    let observers = [ModelContext.willSave, ModelContext.didSave].map { name in
      NotificationCenter.default.addObserver(forName: name, object: nil, queue: nil) { note in
        if let context = note.object as? ModelContext, context.container === container {
          changed.withLock { $0 = true }
        }
      }
    }
    defer { observers.forEach(NotificationCenter.default.removeObserver) }
    let writer = try time.perform { ModelContext(container) }
    writer.autosaveEnabled = false
    var pending = snapshot
    if deleteAll != nil {
      pending.requestDeletion(now: now)
      for row in try time.perform({ try writer.fetch(traces) }) {
        try time.perform { writer.delete(row) }
      }
    }
    guard try pending.check(ids, now: now, in: writer, time: time), self.account() == account else {
      throw CancellationError()
    }
    let result = pending
    let permission = await MainActor.run {
      preferences.completedPhotoImport?.id == importID && preferences[pendingPhotos: account] == snapshot
        ? preferences.photoDeletionPermission : nil
    }
    try DoodlePhoto.reservePhotos(in: container)
    defer { DoodlePhoto.releasePhotos(in: container) }
    guard let permission, !changed.withLock({ $0 }) else { throw CancellationError() }
    try time.perform {
      if let deleteAll { try deleteAll(writer) }
      else if writer.hasChanges { try writer.save() }
      DispatchQueue.main.sync {
        guard preferences.photoDeletionPermission == permission, self.account() == account else { return }
        if deleteAll != nil { recordDeletion(now, account: account) }
        var current = preferences[pendingPhotos: account]
        for id in ids where current.removed[id] == snapshot.removed[id] && current.replaced[id] == snapshot.replaced[id] {
          current.removed[id] = result.removed[id]
          current.replaced[id] = result.replaced[id]
        }
        preferences[pendingPhotos: account] = current
      }
    }
  }
}
