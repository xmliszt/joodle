import Foundation
import SwiftData

struct TracedPhotoDeletion {
  let preferences: UserPreferences
  let isMirrored: (ModelContainer) -> Bool
  let signedIn: () -> Bool
  let account: () -> String?

  private var wantsSync: Bool { preferences.isCloudSyncEnabled && signedIn() }
  private var cutoff: Date? { account().flatMap { preferences.tracedPhotoDeletionDates[$0] } }

  var traces: FetchDescriptor<DoodlePhoto> {
    FetchDescriptor(predicate: #Predicate { $0.role == "traced" })
  }

  func needsConfirmation(in context: ModelContext) throws -> Bool {
    try isMirrored(context.container) || wantsSync || context.fetchCount(traces) > 0
  }

  func creationDate(now: Date = .now) -> Date {
    max(now, (cutoff ?? .distantPast).addingTimeInterval(1))
  }

  @MainActor @discardableResult
  func deleteAll(
    in container: ModelContainer, now: Date = .now,
    commit: @escaping (ModelContext) throws -> Void = { try $0.save() }
  ) throws -> Task<Void, Error>? {
    try deleteAll(in: container, now: now, backgroundTime: {
      DoodlePhoto.backgroundTime(named: "DeletePhotos", expired: $0)
    }, commit: commit)
  }

  @MainActor @discardableResult
  func deleteAll(
    in container: ModelContainer, now: Date = .now, backgroundTime: DoodlePhoto.BackgroundTime,
    commit: @escaping (ModelContext) throws -> Void
  ) throws -> Task<Void, Error>? {
    // A sync preference change only takes effect on the next launch.
    let mirrored = isMirrored(container)
    let account = mirrored ? self.account() : nil
    guard mirrored == wantsSync, !mirrored || account != nil else { throw CocoaError(.fileWriteNoPermission) }
    if let account, preferences.photoImports.account == account, let completed = preferences.photoImports.completed {
      let pending = preferences[pendingPhotos: account]
      if !pending.isEmpty {
        let time = PhotoCleanupTime()
        guard time.begin(backgroundTime) else { throw CancellationError() }
        return Task.detached(priority: .userInitiated) {
          defer { time.finish() }
          try await checkPending(pending, ids: Set(pending.keys), account: account, importID: completed,
                                 now: now, in: container, time: time, deleteAll: commit)
        }
      }
    }
    let writer = ModelContext(container)
    try writer.fetch(traces).forEach(writer.delete)
    try commit(writer)
    if let account {
      recordDeletion(now, account: account)
      // A clock correction can put earlier notes beyond the purge date.
      preferences[pendingPhotos: account] = preferences[pendingPhotos: account].mapValues { min($0, now) }
    }
    return nil
  }

  @MainActor
  func recordDeletion(_ now: Date, account: String) {
    let previous = preferences.tracedPhotoDeletionDates[account] ?? .distantPast
    preferences.tracedPhotoDeletionDates[account] = max(now, previous)
  }

  @MainActor
  func beginImport(_ id: UUID) {
    preferences.photoImports.completed = nil
    preferences.photoImports.active.insert(id)
  }

  @MainActor @discardableResult
  func cleanupAfterImport(
    in container: ModelContainer, id: UUID = UUID(), succeeded: Bool = true, now: Date = .now,
    backgroundTime: DoodlePhoto.BackgroundTime = { DoodlePhoto.backgroundTime(named: "PhotoCleanup", expired: $0) }
  ) -> Task<Void, Error>? {
    preferences.photoImports.completed = nil
    preferences.photoImports.active.remove(id)
    if !succeeded { preferences.photoImports.failed = true }
    guard preferences.photoImports.active.isEmpty else { return nil }
    defer { preferences.photoImports.failed = false }
    guard !preferences.photoImports.failed, preferences.isCloudSyncEnabled,
          isMirrored(container), let account = account() else { return nil }
    preferences.photoImports.account = account
    preferences.photoImports.completed = id
    let pending = preferences[pendingPhotos: account]
    let cutoff = preferences.tracedPhotoDeletionDates[account]
    // An explicit purge before the first import also covers photos already waiting then.
    let due = max(now.addingTimeInterval(-30 * 86_400), cutoff ?? .distantPast)
    let ids = Set(pending.filter { $0.value <= due }.keys)
    guard cutoff != nil || !ids.isEmpty else { return nil }
    let time = PhotoCleanupTime()
    guard time.begin(backgroundTime) else { return nil }
    return Task.detached(priority: .utility) {
      defer { time.finish() }
      do {
        if let cutoff { try deleteLateArrivals(in: container, through: cutoff, time: time) }
        if !ids.isEmpty {
          try await checkPending(pending, ids: ids, account: account, importID: id, now: now, in: container, time: time)
        }
      } catch is CancellationError {}
    }
  }

  func deleteLateArrivals(in container: ModelContainer) throws {
    guard preferences.isCloudSyncEnabled, isMirrored(container), let cutoff else { return }
    try deleteLateArrivals(in: container, through: cutoff, time: PhotoCleanupTime())
  }

  private func deleteLateArrivals(in container: ModelContainer, through cutoff: Date, time: PhotoCleanupTime) throws {
    let writer = try time.perform { ModelContext(container) }
    writer.autosaveEnabled = false
    let expired = FetchDescriptor<DoodlePhoto>(predicate: #Predicate {
      $0.role == "traced" && $0.createdAt != nil && ($0.createdAt ?? cutoff) <= cutoff
    })
    for row in try time.perform({ try writer.fetch(expired) }) {
      try time.perform { writer.delete(row) }
    }
    guard writer.hasChanges, let account = account(),
          preferences.canDeleteTraces(through: cutoff, account: account) else { return }
    try time.perform { try writer.save() }
  }
}
