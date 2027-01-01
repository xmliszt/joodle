import Foundation
import os

/// Finish each store operation before returning the background time to iOS.
final class PhotoCleanupTime: Sendable {
  private struct State {
    var expired = false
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
    let end = state.withLock { state in
      state.expired = true
      defer { state.end = nil }
      return state.end
    }
    end?()
  }

  func perform<T>(_ work: () throws -> T) throws -> T {
    try state.withLock { state in
      guard !state.expired else { throw CancellationError() }
      return try work()
    }
  }
}
