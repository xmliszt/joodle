import Foundation
import SwiftData
import os

struct PendingPhoto: Codable, Equatable {
  let noted: Date
  var firstLook: Date?

  func isDue(at now: Date) -> Bool {
    now.timeIntervalSince(noted) >= 30 * 86_400 && now.timeIntervalSince(firstLook ?? .distantPast) >= 86_400
  }
}

extension TracedPhotoDeletion {
  func checkPending(
    _ snapshot: [UUID: PendingPhoto], due: [UUID: PendingPhoto], now: Date,
    revision: UUID, in container: ModelContainer, time: PhotoCleanupTime,
    read: (Data) throws -> DoodlePhoto.Reference? = DoodlePhoto.Reference.read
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
    var waiting = [UUID: PendingPhoto]()
    var candidates = [UUID: [DoodlePhoto]]()
    for (id, photo) in due {
      let rows = try time.perform { try DoodlePhoto.rows(for: id, in: writer) }
      guard !rows.isEmpty else { continue }
      waiting[id] = PendingPhoto(noted: photo.noted, firstLook: now)
      if photo.firstLook != nil { candidates[id] = rows }
    }
    if try DoodlePhoto.deleteUnlinked(candidates, in: writer, time: time, read: read) {
      for id in candidates.keys { waiting[id] = nil }
    }
    let current = await MainActor.run { preferences.pendingPhotos == snapshot }
    try DoodlePhoto.reservePhotos(in: container)
    defer { DoodlePhoto.releasePhotos(in: container) }
    try time.perform {
      guard current, !changed.withLock({ $0 }),
            try preferences.photoImports.commit(writer, revision: revision) else { return }
      preferences.updatePendingPhotos { pending in
        for (id, photo) in due where pending[id] == photo { pending[id] = waiting[id] }
      }
    }
  }
}
