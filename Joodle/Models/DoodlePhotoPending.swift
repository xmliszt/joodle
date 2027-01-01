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

  func checkPending(
    _ snapshot: [UUID: Date], ids: Set<UUID>, importID: UUID, in container: ModelContainer, time: PhotoCleanupTime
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
    try deleteUnlinked(ids, in: writer, time: time)
    let current = await MainActor.run {
      preferences.pendingPhotos == snapshot && preferences.photoImports.completed == importID
    }
    try DoodlePhoto.reservePhotos(in: container)
    defer { DoodlePhoto.releasePhotos(in: container) }
    guard current, !changed.withLock({ $0 }) else { throw CancellationError() }
    try time.perform {
      if writer.hasChanges { try writer.save() }
      preferences.updatePendingPhotos { pending in
        for id in ids where pending[id] == snapshot[id] { pending[id] = nil }
      }
    }
  }
}
