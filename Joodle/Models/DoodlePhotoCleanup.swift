import Foundation
import SwiftData
import os

/// Finish each store operation before returning the background time to iOS.
final class PhotoCleanupTime: Sendable {
  private struct State {
    var expired = false
    var inFlight = 0
    var end: (@Sendable () -> Void)?
  }

  private let state = OSAllocatedUnfairLock(initialState: State())

  @MainActor
  func begin(_ request: DoodlePhoto.BackgroundTime) -> Bool {
    guard let end = request({ self.finish() }) else { return false }
    let started = state.withLock {
      guard !$0.expired else { return false }
      $0.end = end
      return true
    }
    if !started { end() }
    return started
  }

  func finish() {
    update { $0.expired = true }
  }

  func perform<T>(_ work: () throws -> T) throws -> T {
    try state.withLock { state in
      guard !state.expired else { throw CancellationError() }
      state.inFlight += 1
    }
    defer { update { $0.inFlight -= 1 } }
    return try work()
  }

  private func update(_ change: (inout State) -> Void) {
    let end = state.withLock { state -> (@Sendable () -> Void)? in
      change(&state)
      guard state.expired, state.inFlight == 0 else { return nil }
      defer { state.end = nil }
      return state.end
    }
    end?()
  }
}

/// A restore can reuse an existing JPEG up to its final save.
extension DoodlePhoto {
  private static let photoWriters = OSAllocatedUnfairLock(initialState: Set<ObjectIdentifier>())

  static func reservePhotos(in container: ModelContainer) throws {
    guard photoWriters.withLock({ $0.insert(ObjectIdentifier(container)).inserted }) else {
      throw CocoaError(.fileLocking)
    }
  }

  static func releasePhotos(in container: ModelContainer) {
    _ = photoWriters.withLock { $0.remove(ObjectIdentifier(container)) }
  }
}

final class PhotoImports: Sendable {
  private struct State {
    var active = Set<UUID>()
    var failed = false
    var revision = UUID()
  }

  private let state = OSAllocatedUnfairLock(initialState: State())

  var current: UUID? { state.withLock { $0.active.isEmpty ? $0.revision : nil } }

  func invalidate() { state.withLock { $0.revision = UUID() } }

  func begin(_ id: UUID) {
    state.withLock {
      $0.revision = UUID()
      $0.active.insert(id)
    }
  }

  func finish(_ id: UUID, succeeded: Bool) -> Bool {
    state.withLock { state in
      state.revision = UUID()
      state.active.remove(id)
      if !succeeded { state.failed = true }
      guard state.active.isEmpty else { return false }
      defer { state.failed = false }
      return !state.failed
    }
  }

  func commit(
    _ context: ModelContext, revision: UUID, save: (ModelContext) throws -> Void = { try $0.save() }
  ) throws -> Bool {
    try state.withLockUnchecked {
      guard $0.revision == revision else { return false }
      if context.hasChanges { try save(context) }
      return true
    }
  }
}
