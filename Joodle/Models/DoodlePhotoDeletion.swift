import Foundation
import SwiftData

struct TracedPhotoDeletion {
  let preferences: UserPreferences
  let isMirrored: (ModelContainer) -> Bool
  let account: () -> String?

  private var cutoff: Date? { account().flatMap { preferences.tracedPhotoDeletionDates[$0] } }

  private var traces: FetchDescriptor<DoodlePhoto> {
    FetchDescriptor(predicate: #Predicate { $0.role == "traced" })
  }

  func needsConfirmation(in context: ModelContext) throws -> Bool {
    try isMirrored(context.container) || (preferences.isCloudSyncEnabled && account() != nil)
      || context.fetchCount(traces) > 0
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
    let account = preferences.isCloudSyncEnabled ? self.account() : nil
    guard mirrored == (account != nil) else { throw CocoaError(.fileWriteNoPermission) }
    let writer = ModelContext(container)
    try writer.fetch(traces).forEach(writer.delete)
    try commit(writer)
    if let account {
      let previous = preferences.tracedPhotoDeletionDates[account] ?? .distantPast
      preferences.tracedPhotoDeletionDates[account] = max(now, previous)
    }
  }

  @discardableResult
  func cleanupAfterImport(in container: ModelContainer) -> Task<Void, Never> {
    Task.detached(priority: .utility) {
      try? deleteLateArrivals(in: container)
    }
  }

  func deleteLateArrivals(in container: ModelContainer) throws {
    guard preferences.isCloudSyncEnabled, isMirrored(container), let cutoff else { return }
    let writer = ModelContext(container)
    let expired = FetchDescriptor<DoodlePhoto>(predicate: #Predicate {
      $0.role == "traced" && $0.createdAt != nil && ($0.createdAt ?? cutoff) <= cutoff
    })
    try writer.fetch(expired).forEach(writer.delete)
    try writer.save()
  }
}
