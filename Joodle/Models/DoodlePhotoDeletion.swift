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

  @MainActor @discardableResult
  func cleanupAfterImport(in container: ModelContainer) -> Task<Void, Error>? {
    guard preferences.isCloudSyncEnabled, isMirrored(container), let cutoff else { return nil }
    return Task.detached(priority: .utility) {
      try deleteLateArrivals(in: container, through: cutoff)
    }
  }

  func deleteLateArrivals(in container: ModelContainer) throws {
    guard preferences.isCloudSyncEnabled, isMirrored(container), let cutoff else { return }
    try deleteLateArrivals(in: container, through: cutoff)
  }

  private func deleteLateArrivals(in container: ModelContainer, through cutoff: Date) throws {
    let writer = ModelContext(container)
    writer.autosaveEnabled = false
    let expired = FetchDescriptor<DoodlePhoto>(predicate: #Predicate {
      $0.role == "traced" && $0.createdAt != nil && ($0.createdAt ?? cutoff) <= cutoff
    })
    try writer.fetch(expired).forEach(writer.delete)
    guard writer.hasChanges, let account = account() else { return }
    try preferences.commitTraceCleanup(through: cutoff, account: account) { try writer.save() }
  }
}
