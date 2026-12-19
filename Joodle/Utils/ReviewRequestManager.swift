import Foundation

@MainActor
final class ReviewRequestManager {
  static let shared = ReviewRequestManager(
    defaults: .standard, version: AppEnvironment.appVersion,
    track: { AnalyticsManager.shared.track($0) }
  )

  private static let activityKey = "review_activity_days"
  private static let versionsKey = "review_attempted_versions"
  private static let attemptKey = "review_last_attempt"
  private static let legacyKeys = ["has_requested_review_for_10_entries", "has_requested_review_trial_end"]

  private let defaults: UserDefaults
  private let version: String
  private let now: () -> Date
  private let track: (AnalyticsManager.Event) -> Void
  private var suppressed = false
  private var activeStoreOperations = 0
  private var pendingScene: UUID?
  private var onEnd: (() -> Void)?
  private var idleTask: Task<Void, Never>?

  init(
    defaults: UserDefaults, version: String, now: @escaping () -> Date = Date.init,
    track: @escaping (AnalyticsManager.Event) -> Void
  ) {
    self.defaults = defaults
    self.version = version
    self.now = now
    self.track = track
    if Self.legacyKeys.contains(where: defaults.bool(forKey:)), defaults.object(forKey: Self.attemptKey) == nil {
      defaults.set(now(), forKey: Self.attemptKey)
    }
  }

  private var versions: [String] {
    defaults.stringArray(forKey: Self.versionsKey) ?? []
  }

  private var canRequest: Bool {
    guard !suppressed, !versions.contains(version) else { return false }
    guard let last = defaults.object(forKey: Self.attemptKey) as? Date else { return true }
    return now().timeIntervalSince(last) >= 120 * 24 * 60 * 60
  }

  private func recordAttempt() {
    defaults.set(now(), forKey: Self.attemptKey)
    defaults.set(versions + [version], forKey: Self.versionsKey)
  }

  private var activityDays: Set<String> {
    Set(defaults.stringArray(forKey: Self.activityKey) ?? [])
  }

  func recordActivityDay(on date: CalendarDate? = nil) {
    var days = activityDays
    let activityDate = date ?? CalendarDate.from(now())
    if days.count < 3, days.insert(activityDate.dateString).inserted {
      defaults.set(Array(days), forKey: Self.activityKey)
    }
  }

  @discardableResult
  func reserve(in scene: UUID, onEnd: (() -> Void)? = nil) -> Bool {
    guard pendingScene == nil, canRequest, activityDays.count >= 3 else { return false }
    pendingScene = scene
    self.onEnd = onEnd
    track(.reviewEligible)
    return true
  }

  func calendarReady(
    in scene: UUID, stillReady: @escaping () -> Bool, request: @escaping () -> Void
  ) {
    guard pendingScene == scene, idleTask == nil else { return }
    guard stillReady() else { return cancel(in: scene) }
    idleTask = Task { [weak self] in
      do {
        try await Task.sleep(for: .seconds(2))
      } catch {
        return
      }
      guard let self, !Task.isCancelled, self.pendingScene == scene else { return }
      self.idleTask = nil
      self.cancel(in: scene)
      guard self.canRequest, stillReady() else { return }
      request()
      self.recordAttempt()
      self.track(.reviewRequested)
    }
  }

  func cancel(in scene: UUID) {
    guard pendingScene == scene else { return }
    idleTask?.cancel()
    idleTask = nil
    pendingScene = nil
    onEnd?()
    onEnd = nil
  }

  func suppressForSession() {
    suppressed = true
    if let pendingScene { cancel(in: pendingScene) }
  }

  @discardableResult
  func startStoreOperation(_ operation: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
    storeOperationStarted()
    return Task {
      defer { storeOperationEnded() }
      await operation()
    }
  }

  func withStoreOperation(_ operation: () async -> Void) async {
    storeOperationStarted()
    defer { storeOperationEnded() }
    await operation()
  }

  func storeOperationStarted() {
    activeStoreOperations += 1
    suppressForSession()
  }

  func storeOperationEnded() {
    activeStoreOperations -= 1
    suppressForSession()
  }

  func appEnteredBackground() {
    if let pendingScene { cancel(in: pendingScene) }
    suppressed = activeStoreOperations > 0
  }
}
