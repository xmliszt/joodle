import Foundation
import SwiftData

struct TracedPhotoDeletion {
  let preferences: UserPreferences
  let isMirrored: (ModelContainer) -> Bool
  let signedIn: () -> Bool
  let account: () -> String?

  private var wantsSync: Bool { preferences.isCloudSyncEnabled && signedIn() }
  private var cutoff: Date? { account().flatMap { preferences.tracedPhotoDeletionDates[$0] } }

  private var traces: FetchDescriptor<DoodlePhoto> {
    FetchDescriptor(predicate: #Predicate { $0.role == "traced" })
  }

  func needsConfirmation(in context: ModelContext) throws -> Bool {
    try isMirrored(context.container) || wantsSync || context.fetchCount(traces) > 0
  }

  func creationDate(now: Date = .now) -> Date {
    max(now, (cutoff ?? .distantPast).addingTimeInterval(1))
  }

  func deleteAll(
    in container: ModelContainer, now: Date = .now,
    commit: (ModelContext) throws -> Void = { try $0.save() }
  ) throws {
    // A sync preference change only takes effect on the next launch.
    let mirrored = isMirrored(container)
    let account = mirrored ? self.account() : nil
    guard mirrored == wantsSync, !mirrored || account != nil else { throw CocoaError(.fileWriteNoPermission) }
    let writer = ModelContext(container)
    try writer.fetch(traces).forEach(writer.delete)
    try commit(writer)
    if let account {
      let previous = preferences.tracedPhotoDeletionDates[account] ?? .distantPast
      preferences.tracedPhotoDeletionDates[account] = max(now, previous)
    }
  }

  /// Track imports until restart even when the sync preference hides progress.
  @MainActor @discardableResult
  func shouldReportSyncEvent(
    in container: ModelContainer, isImport: Bool, id: UUID, endDate: Date? = nil, succeeded: Bool = false
  ) -> Bool {
    if isImport {
      if endDate == nil { preferences.photoImports.begin(id) }
      else { cleanupAfterImport(in: container, id: id, succeeded: succeeded) }
    }
    return preferences.isCloudSyncEnabled
  }

  @MainActor @discardableResult
  func cleanupAfterImport(
    in container: ModelContainer, id: UUID = UUID(), succeeded: Bool = true, now: Date = .now,
    backgroundTime: DoodlePhoto.BackgroundTime = { DoodlePhoto.backgroundTime(named: "PhotoCleanup", expired: $0) }
  ) -> Task<Void, Error>? {
    guard preferences.photoImports.finish(id, succeeded: succeeded),
          preferences.isCloudSyncEnabled, isMirrored(container) else { return nil }
    return cleanup(in: container, now: now, cutoff: cutoff, backgroundTime: backgroundTime)
  }

  @MainActor
  func cleanupAtLaunch(
    in container: ModelContainer, now: Date = .now,
    backgroundTime: DoodlePhoto.BackgroundTime = { DoodlePhoto.backgroundTime(named: "PhotoCleanup", expired: $0) }
  ) -> Task<Void, Error>? {
    guard !isMirrored(container) else { return nil }
    return cleanup(in: container, now: now, cutoff: nil, backgroundTime: backgroundTime)
  }

  @MainActor
  private func cleanup(
    in container: ModelContainer, now: Date, cutoff: Date?, backgroundTime: DoodlePhoto.BackgroundTime
  ) -> Task<Void, Error>? {
    guard let revision = preferences.photoImports.current else { return nil }
    let pending = preferences.pendingPhotos
    let due = pending.filter { $0.value.isDue(at: now) }
    guard cutoff != nil || !due.isEmpty else { return nil }
    let time = PhotoCleanupTime()
    guard time.begin(backgroundTime) else { return nil }
    return Task.detached(priority: .utility) {
      defer { time.finish() }
      do {
        if let cutoff { try deleteLateArrivals(in: container, through: cutoff, time: time) }
        if !due.isEmpty {
          try await checkPending(pending, due: due, now: now, revision: revision, in: container, time: time)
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
