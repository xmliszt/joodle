import Foundation
import SwiftData

struct PendingPhotos: Codable, Equatable {
  var replaced = [UUID: Date]()
  var removed = [UUID: Date]()
}

extension TracedPhotoDeletion {
  @MainActor
  func rememberMissing(_ missing: Set<UUID>, in container: ModelContainer) {
    guard isMirrored(container), let account = account() else { return }
    var pending = preferences[pendingPhotos: account]
    for id in missing { pending.removed[id] = .now }
    preferences[pendingPhotos: account] = pending
  }
}
