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
  private func deleteUnlinked(
    _ rows: [UUID: [DoodlePhoto]], in reader: ModelContext, time: PhotoCleanupTime
  ) throws -> Bool {
    var candidates = rows
    let days = try time.perform { try reader.fetch(FetchDescriptor<DayEntry>()) }
    for day in days {
      let drawings = try time.perform { day.canEditDoodles ? day.drawingBytes : nil }
      guard let drawings else { return false }
      for drawing in drawings where !drawing.isEmpty {
        do {
          if let link = try DoodlePhoto.Reference.read(drawing) {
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

  func checkPending(
    _ snapshot: [UUID: PendingPhoto], due: [UUID: PendingPhoto], now: Date,
    importID: UUID?, in container: ModelContainer, time: PhotoCleanupTime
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
    if !candidates.isEmpty, try deleteUnlinked(candidates, in: writer, time: time) {
      for id in candidates.keys { waiting[id] = nil }
    }
    let current = await MainActor.run {
      preferences.pendingPhotos == snapshot && preferences.photoImports.completed == importID
    }
    try DoodlePhoto.reservePhotos(in: container)
    defer { DoodlePhoto.releasePhotos(in: container) }
    guard current, !changed.withLock({ $0 }) else { throw CancellationError() }
    try time.perform {
      if writer.hasChanges { try writer.save() }
      preferences.updatePendingPhotos { pending in
        for (id, photo) in due where pending[id] == photo { pending[id] = waiting[id] }
      }
    }
  }
}
