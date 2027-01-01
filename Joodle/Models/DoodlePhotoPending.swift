import Foundation
import SwiftData
import os

extension TracedPhotoDeletion {
  private func deleteUnlinked(_ ids: Set<UUID>, in reader: ModelContext, time: PhotoCleanupTime) throws {
    var candidates = [UUID: [DoodlePhoto]]()
    for id in ids {
      let rows = try time.perform { try DoodlePhoto.rows(for: id, in: reader) }
      if !rows.isEmpty { candidates[id] = rows }
    }
    guard !candidates.isEmpty else { return }
    let days = try time.perform { try reader.fetch(FetchDescriptor<DayEntry>()) }
    for day in days {
      let drawings = try time.perform { day.canEditDoodles ? day.drawingBytes : nil }
      guard let drawings else { throw CancellationError() }
      for drawing in drawings {
        do {
          if let link = try DoodlePhoto.Reference.read(drawing) {
            candidates[link.photoID] = nil
          }
        } catch { throw CancellationError() }
      }
    }
    for rows in candidates.values {
      try time.perform {
        for row in rows where row.role.flatMap(PhotoLink.Role.init(rawValue:)) != nil { reader.delete(row) }
      }
    }
  }

  @MainActor
  func rememberRemoval(_ ids: Set<UUID>, in container: ModelContainer) {
    guard isMirrored(container), let account = account() else { return }
    var pending = preferences[pendingPhotos: account]
    for id in ids { pending[id] = creationDate() }
    preferences[pendingPhotos: account] = pending
  }

  func checkPending(
    _ snapshot: [UUID: Date], ids: Set<UUID>, account: String, importID: UUID,
    now: Date, in container: ModelContainer, time: PhotoCleanupTime,
    deleteAll: ((ModelContext) throws -> Void)? = nil
  ) async throws {
    let changed = OSAllocatedUnfairLock(initialState: false)
    let observer = NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: nil, queue: nil) { note in
      if let context = note.object as? ModelContext, context.container === container {
        changed.withLock { $0 = true }
      }
    }
    defer { NotificationCenter.default.removeObserver(observer) }
    let writer = try time.perform { ModelContext(container) }
    writer.autosaveEnabled = false
    if deleteAll != nil {
      for row in try time.perform({ try writer.fetch(traces) }) {
        try time.perform { writer.delete(row) }
      }
    }
    try deleteUnlinked(ids, in: writer, time: time)
    guard self.account() == account else { throw CancellationError() }
    let session = await MainActor.run {
      preferences.photoImports.completed == importID && preferences[pendingPhotos: account] == snapshot
        ? preferences.photoImports : nil
    }
    try DoodlePhoto.reservePhotos(in: container)
    defer { DoodlePhoto.releasePhotos(in: container) }
    guard let session, !changed.withLock({ $0 }) else { throw CancellationError() }
    try time.perform {
      if let deleteAll { try deleteAll(writer) }
      else if writer.hasChanges { try writer.save() }
      DispatchQueue.main.sync {
        guard preferences.photoImports === session, self.account() == account else { return }
        if deleteAll != nil { recordDeletion(now, account: account) }
        var current = preferences[pendingPhotos: account]
        for id in ids where current[id] == snapshot[id] { current[id] = nil }
        preferences[pendingPhotos: account] = current
      }
    }
  }
}
