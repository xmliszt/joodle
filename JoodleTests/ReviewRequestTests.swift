import Foundation
import SwiftData
import StoreKit
import SwiftUI
import Testing
@testable import Joodle

@MainActor
struct ReviewRequestTests {
  private let suite = "ReviewRequestTests.\(UUID())"
  private let scene = UUID()
  private let day: TimeInterval = 86_400
  private let start = Date(timeIntervalSince1970: 1_800_000_000)

  private var defaults: UserDefaults { UserDefaults(suiteName: suite)! }

  /// Wait longer than the manager's idle time. The manager starts that time in a
  /// new task, which waits its turn on the main actor, up to a second in a full
  /// run. This wait starts in a task behind it, so it cannot end first.
  private func waitPastIdleTime() async throws {
    try await Task { try await Task.sleep(for: .milliseconds(2200)) }.value
  }

  /// Wait until `condition` is true or 30 seconds have passed.
  private func wait(until condition: () -> Bool) async throws {
    let limit = ContinuousClock.now + .seconds(30)
    while !condition(), ContinuousClock.now < limit { try await Task.sleep(for: .milliseconds(20)) }
  }

  @Test func normalSaveCountsOnlyChangedPersistedDoodlesOnTheActivityDay() throws {
    defer { defaults.removePersistentDomain(forName: suite) }
    let container = try ModelContainer(
      for: DayEntry.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
    )
    let context = container.mainContext
    let date = CalendarDate(year: 2020, month: 1, day: 2)
    let slot = DayEntry.DrawingSlot(date: date, entry: nil, index: 0)
    var now = start
    let manager = ReviewRequestManager(defaults: defaults, version: "1", now: { now }, track: { _ in })
    var saves = 0
    func saved() {
      saves += 1
    }

    let bytes = Data("stroke".utf8)
    let result = try DrawingCanvasView.persistDrawing(review: manager, onSaved: saved) { try slot.save(bytes, in: context) }
    let persisted = try #require(result)
    #expect(try context.fetch(FetchDescriptor<DayEntry>()).first?.drawingData == bytes)
    #expect(defaults.stringArray(forKey: "review_activity_days") == [CalendarDate.from(start).dateString])
    #expect(saves == 1)
    now.addTimeInterval(day)
    _ = try DrawingCanvasView.persistDrawing(review: manager, onSaved: saved) { try persisted.save(bytes, in: context) }
    _ = try DrawingCanvasView.persistDrawing(review: manager, onSaved: saved) { try persisted.save(nil, in: context) }
    #expect(throws: CocoaError.self) {
      _ = try DrawingCanvasView.persistDrawing(review: manager, onSaved: saved) { throw CocoaError(.fileWriteUnknown) }
    }
    #expect(saves == 1)
    #expect(defaults.stringArray(forKey: "review_activity_days") == [CalendarDate.from(start).dateString])
  }

  @Test func onlyASavedTraceCountsTowardTheThirdDay() throws {
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(["2025-01-01", "2025-01-02"], forKey: "review_activity_days")
    let manager = ReviewRequestManager(defaults: defaults, version: "1", now: { start }, track: { _ in })
    let container = try ModelContainer(
      for: DayEntry.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
    )
    let date = CalendarDate(year: 2020, month: 1, day: 2)
    let slot = DayEntry.DrawingSlot(date: date, entry: nil, index: 0)
    let target = try #require(TrialTraceTarget(scene: scene, date: date, year: date.year, entry: nil))
    let other = TrialTraceTarget(scene: UUID(), date: date, year: date.year, entry: nil)
    var saves = 0
    func save(current: TrialTraceTarget?) throws {
      _ = try DrawingCanvasView.persistDrawing(review: manager, onSaved: { saves += 1 }) {
        try target.save(Data("trace".utf8), slot: slot, current: current, in: container.mainContext)
      }
    }

    try save(current: other)
    #expect(saves == 0)
    #expect(!manager.reserve(in: scene))
    try save(current: target)
    #expect(saves == 1)
    #expect(manager.reserve(in: scene))
    try save(current: target)
    #expect(saves == 1)
  }

  @Test func onboardingSaveAndRecoveryCountOnlyTheOriginalActivityDay() throws {
    defer { defaults.removePersistentDomain(forName: suite) }
    var now = start
    var events: [AnalyticsManager.Event] = []
    let manager = ReviewRequestManager(defaults: defaults, version: "1", now: { now }, track: { events.append($0) })
    let container = try ModelContainer(
      for: DayEntry.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
    )
    let context = container.mainContext
    let firstDay = CalendarDate.from(start)
    let drawing = Data("[]".utf8)
    #expect(throws: CocoaError.self) {
      try OnboardingViewModel.persistDrawing(drawing, context: context, date: firstDay, premium: false,
          limit: 7, onboardingDefaults: defaults, review: manager) { _ in throw CocoaError(.fileWriteUnknown) }
    }
    #expect(defaults.stringArray(forKey: "review_activity_days") == nil)
    _ = try OnboardingViewModel.persistDrawing(drawing, context: context, date: firstDay, premium: false,
        limit: 7, onboardingDefaults: defaults, review: manager) { writer in
      now = start.addingTimeInterval(day)
      try writer.save()
    }
    #expect(defaults.stringArray(forKey: "review_activity_days") == [firstDay.dateString])

    defaults.removeObject(forKey: "review_activity_days")
    _ = try OnboardingViewModel.persistDrawing(drawing, context: context, date: .from(now), premium: false,
        limit: 7, onboardingDefaults: defaults, review: manager)
    #expect(try context.fetchCount(SubscriptionManager.drawnDays) == 1)
    #expect(defaults.stringArray(forKey: "review_activity_days") == [firstDay.dateString])
    #expect(events.isEmpty)

    for offset in [1, 2] {
      now = start.addingTimeInterval(Double(offset) * day)
      let slot = DayEntry.DrawingSlot(date: .from(now), entry: nil, index: 0)
      _ = try DrawingCanvasView.persistDrawing(review: manager, onSaved: nil) { try slot.save(drawing, in: context) }
      #expect(manager.reserve(in: scene) == (offset == 2))
    }
    #expect(events == [.reviewEligible])
  }

  @Test func thirdDistinctDayReservesOnlyTheOriginatingWindowUntilIdle() async throws {
    defer { defaults.removePersistentDomain(forName: suite) }
    var now = start
    var events: [AnalyticsManager.Event] = []
    let manager = ReviewRequestManager(defaults: defaults, version: "1", now: { now }, track: { events.append($0) })
    for offset in [0, 1, 0, 1] {
      now = start.addingTimeInterval(Double(offset) * day)
      manager.recordActivityDay()
      manager.reserve(in: scene)
    }
    #expect(events.isEmpty)
    now = start.addingTimeInterval(2 * day)
    manager.recordActivityDay()
    manager.reserve(in: scene)
    let other = UUID()
    manager.reserve(in: other)
    manager.calendarReady(in: other, stillReady: { true }) { Issue.record("Wrong scene") }
    manager.cancel(in: other)
    try await waitPastIdleTime()
    #expect(events == [.reviewEligible])
    var requests = 0
    let readyAt = ContinuousClock.now
    manager.calendarReady(in: scene, stillReady: { true }) {
      requests += 1
      #expect(ContinuousClock.now - readyAt > .seconds(1))
      #expect(defaults.object(forKey: "review_last_attempt") == nil)
    }
    manager.calendarReady(in: scene, stillReady: { true }) { Issue.record("Duplicate request") }
    try await wait { requests > 0 }
    #expect(requests == 1)
    #expect(events == [.reviewEligible, .reviewRequested])
    #expect(defaults.stringArray(forKey: "review_attempted_versions") == ["1"])
    let next = ReviewRequestManager(defaults: defaults, version: "2", now: { now }, track: { _ in })
    #expect(!next.reserve(in: scene))
    now.addTimeInterval(120 * day)
    let relaunched = ReviewRequestManager(defaults: defaults, version: "1", now: { now }, track: { _ in })
    #expect(!relaunched.reserve(in: scene))
    #expect(next.reserve(in: scene))
  }

  @Test(arguments: ["navigation", "modal", "background", "paywall"])
  func interruptedIdleNeverConsumesAnAttempt(reason: String) async throws {
    let key = "\(suite).\(reason)"
    let store = try #require(UserDefaults(suiteName: key))
    defer { store.removePersistentDomain(forName: key) }
    store.set(["a", "b", "c"], forKey: "review_activity_days")
    var events: [AnalyticsManager.Event] = []
    let manager = ReviewRequestManager(defaults: store, version: "1", track: { events.append($0) })
    var ready = true
    var observing = true
    manager.reserve(in: scene, onEnd: { observing = false })
    manager.calendarReady(in: scene, stillReady: { ready }) { Issue.record("Interrupted request") }
    switch reason {
    case "modal": ready = false
    case "background": manager.appEnteredBackground()
    case "paywall":
      manager.suppressForSession()
      manager.reserve(in: scene)
      manager.appEnteredBackground()
    default: manager.cancel(in: scene)
    }
    try await waitPastIdleTime()
    try await wait { !observing }
    #expect(!observing)
    #expect(store.object(forKey: "review_last_attempt") == nil)
    #expect(events == [.reviewEligible])
    manager.reserve(in: scene)
    #expect(events == [.reviewEligible, .reviewEligible])
  }

  @Test func purchaseOrRestoreSpanningBackgroundSuppressesBothSessions() {
    defer { defaults.removePersistentDomain(forName: suite) }
    var now = start
    let manager = ReviewRequestManager(defaults: defaults, version: "1", now: { now }, track: { _ in })
    manager.storeOperationStarted()
    for _ in 0..<3 {
      manager.recordActivityDay()
      #expect(!manager.reserve(in: scene))
      now.addTimeInterval(day)
    }
    manager.appEnteredBackground()
    #expect(!manager.reserve(in: scene))
    manager.storeOperationEnded()
    #expect(!manager.reserve(in: scene))
    manager.appEnteredBackground()
    #expect(manager.reserve(in: scene))
  }

  @Test(arguments: ["has_requested_review_for_10_entries", "has_requested_review_trial_end"])
  func legacyFlagStartsOnlyOneCooldownWithoutConsumingTheRelease(flag: String) throws {
    let key = "\(suite).\(flag)"
    let store = try #require(UserDefaults(suiteName: key))
    defer { store.removePersistentDomain(forName: key) }
    store.set(true, forKey: flag)
    store.set(["2025-01-01", "2025-01-02", "2025-01-03"], forKey: "review_activity_days")
    func launch(at date: Date) -> ReviewRequestManager {
      ReviewRequestManager(defaults: store, version: "1", now: { date }, track: { _ in })
    }
    #expect(!launch(at: start).reserve(in: scene))
    let boundary = start.addingTimeInterval(120 * day)
    #expect(!launch(at: boundary.addingTimeInterval(-1)).reserve(in: scene))
    #expect(launch(at: boundary).reserve(in: scene))
    #expect(store.object(forKey: "review_last_attempt") as? Date == start)
    #expect(store.object(forKey: "review_attempted_versions") == nil)
  }

  @Test func thirdDayFallbackNeedsAnotherChangedForegroundSave() throws {
    defer { defaults.removePersistentDomain(forName: suite) }
    let container = try ModelContainer(
      for: DayEntry.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
    )
    let context = container.mainContext
    let slot = DayEntry.DrawingSlot(date: CalendarDate(year: 2020, month: 1, day: 1), entry: nil, index: 0)
    defaults.set(["2025-01-01", "2025-01-02"], forKey: "review_activity_days")
    var events: [AnalyticsManager.Event] = []
    let manager = ReviewRequestManager(defaults: defaults, version: "1", now: { start }, track: { events.append($0) })
    manager.appEnteredBackground()
    let stroke = Data("stroke".utf8)
    let fallback = try DrawingCanvasView.persistDrawing(review: manager, onSaved: nil) {
      try slot.save(stroke, in: context)
    }
    let saved = try #require(fallback)
    let days = try #require(defaults.stringArray(forKey: "review_activity_days"))
    #expect(days.count == 3)
    #expect(days.contains(CalendarDate.from(start).dateString))
    manager.calendarReady(in: scene, stillReady: { true }) { Issue.record("Stale reservation") }
    func reserve() { manager.reserve(in: scene) }
    _ = try DrawingCanvasView.persistDrawing(review: manager, onSaved: reserve) {
      try saved.save(stroke, in: context)
    }
    #expect(events.isEmpty)
    _ = try DrawingCanvasView.persistDrawing(review: manager, onSaved: reserve) {
      try saved.save(Data("changed".utf8), in: context)
    }
    #expect(events == [.reviewEligible])
    #expect(defaults.stringArray(forKey: "review_activity_days") == days)
  }

  @Test func verifiedPurchaseSuppressesThroughFinishButRenewalDoesNot() async {
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(["2025-01-01", "2025-01-02", "2025-01-03"], forKey: "review_activity_days")
    let manager = ReviewRequestManager(defaults: defaults, version: "1", track: { _ in })
    var processed: [StoreKit.Transaction.Reason] = []
    await StoreKitManager.processUpdate(reason: .purchase, review: manager) {
      processed.append(.purchase)
      #expect(!manager.reserve(in: scene))
      await Task.yield()
      manager.appEnteredBackground()
      #expect(!manager.reserve(in: scene))
      await Task.yield()
      manager.appEnteredBackground()
      #expect(!manager.reserve(in: scene))
    }
    #expect(!manager.reserve(in: scene))
    manager.appEnteredBackground()
    await StoreKitManager.processUpdate(reason: .renewal, review: manager) {
      processed.append(.renewal)
      #expect(manager.reserve(in: scene))
      manager.cancel(in: scene)
    }
    #expect(manager.reserve(in: scene))
    #expect(processed == [.purchase, .renewal])
  }

  @MainActor
  private final class SuspendedRefresh {
    let (started, signal) = AsyncStream<Void>.makeStream()
    let (waiting, release) = AsyncStream<Void>.makeStream()

    func run() async {
      signal.finish()
      for await _ in waiting {}
    }

    func checkSuppression(_ manager: ReviewRequestManager, in scene: UUID) async {
      for await _ in started {}
      manager.appEnteredBackground()
      #expect(!manager.reserve(in: scene))
      #expect(!manager.reserve(in: UUID()))
      release.finish()
    }
  }

  @Test func settingsRestoreSuppressesThroughSubscriptionRefreshAndAllowsNextSession() async throws {
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(["a", "b", "c"], forKey: "review_activity_days")
    var events: [AnalyticsManager.Event] = []
    let manager = ReviewRequestManager(defaults: defaults, version: "1", track: { events.append($0) })
    let refresh = SuspendedRefresh()
    var restored = false
    let work = SubscriptionsView.restorePurchases(review: manager, restore: {
      await manager.withStoreOperation { restored = true }
    }, refresh: {
      #expect(restored)
      await refresh.run()
    })
    manager.appEnteredBackground()
    #expect(!manager.reserve(in: scene))
    await refresh.checkSuppression(manager, in: scene)
    await work.value
    #expect(!manager.reserve(in: scene))
    #expect(events.isEmpty)
    manager.appEnteredBackground()
    #expect(manager.reserve(in: scene))
    var requests = 0
    manager.calendarReady(in: scene, stillReady: { true }) { requests += 1 }
    try await wait { requests > 0 }
    #expect(requests == 1)
    #expect(events == [.reviewEligible, .reviewRequested])
  }

  @Test(arguments: [true, false])
  func regularPaywallSuppressesThroughStandaloneDismissal(redemption: Bool) async throws {
    let key = "\(suite).\(redemption)"
    let store = try #require(UserDefaults(suiteName: key))
    defer { store.removePersistentDomain(forName: key) }
    store.set(["a", "b", "c"], forKey: "review_activity_days")
    let manager = ReviewRequestManager(defaults: store, version: "1", track: { _ in })
    let actions = PaywallActions(review: manager)
    let entitlements = SuspendedRefresh()
    let subscription = SuspendedRefresh()
    var completion: Task<Void, Never>?
    var dismissed = false
    var active = false
    let configuration = PaywallConfiguration(onRestoreComplete: {
      completion = StandalonePaywallView.refreshAndDismiss(
        review: manager, refresh: subscription.run, dismiss: { dismissed = true }
      )
    })
    let work: Task<Void, Never>
    if redemption {
      work = actions.redeem(.success(()), request: nil, configuration: configuration, active: active) {
        await entitlements.run()
        active = true
      }
    } else {
      work = manager.startStoreOperation {
        await actions.restore(configuration, active: active) { _ in
          await manager.withStoreOperation { await entitlements.run() }
          active = true
          return .success(true)
        }
      }
    }
    manager.appEnteredBackground()
    #expect(!manager.reserve(in: scene))
    await entitlements.checkSuppression(manager, in: scene)
    await work.value
    let followUp = try #require(completion)
    #expect(!dismissed)
    await subscription.checkSuppression(manager, in: scene)
    await followUp.value
    #expect(dismissed)
    #expect(!manager.reserve(in: scene))
    manager.appEnteredBackground()
    #expect(manager.reserve(in: scene))
  }

  @Test func acceptedPurchaseSuppressesUntilThePaywallRefreshFinishes() async throws {
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(["a", "b", "c"], forKey: "review_activity_days")
    let manager = ReviewRequestManager(defaults: defaults, version: "1", track: { _ in })
    let actions = PaywallActions(review: manager)
    let subscription = SuspendedRefresh()
    let product = JoodleProducts.lifetimePromo
    actions.selectedProductID = product
    let request = try #require(actions.reserveSlide(product))
    var celebrated = false
    let work = manager.startStoreOperation {
      await actions.purchase(PaywallConfiguration(), request: request, productID: product,
                             selection: { actions.selectedProductID }, active: false, celebrate: { celebrated = true }) {
        await manager.withStoreOperation {}
        await subscription.run()
        return true
      }
    }
    await subscription.checkSuppression(manager, in: scene)
    #expect(!celebrated)
    await work.value
    #expect(celebrated)
    #expect(!manager.reserve(in: scene))
    manager.appEnteredBackground()
    #expect(manager.reserve(in: scene))
  }

  @Test func stickerRefreshOutlivingThePaywallTimeoutStillSuppresses() async throws {
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(["a", "b", "c"], forKey: "review_activity_days")
    let manager = ReviewRequestManager(defaults: defaults, version: "1", track: { _ in })
    let subscription = SuspendedRefresh()
    let (finished, signal) = AsyncStream<Void>.makeStream()
    let actions = PaywallActions(timeout: .zero, review: manager, refresh: {
      await subscription.run()
      signal.finish()
    }, ready: { _, _ in false })
    let product = JoodleProducts.yearly
    actions.selectedProductID = product
    let request = try #require(actions.reserveSlide(product))
    let configuration = PaywallConfiguration(verifyStickerPurchase: { _ in .free })
    await actions.purchase(configuration, request: request, productID: product,
                           selection: { product }, active: false) {
      actions.beginPurchase(request, productID: product, selection: product)
    }
    #expect(!actions.busy)
    actions.dismiss()
    await subscription.checkSuppression(manager, in: scene)
    for await _ in finished {}
    #expect(!manager.reserve(in: scene))
    manager.appEnteredBackground()
    #expect(manager.reserve(in: scene))
  }

  @Test func standaloneRedemptionSuppressesOnlyAfterPresentation() throws {
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(["2025-01-01", "2025-01-02", "2025-01-03"], forKey: "review_activity_days")
    let manager = ReviewRequestManager(defaults: defaults, version: "1", track: { _ in })
    let windows = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }
    let window = try #require(windows.first)
    func content(presented: Bool) -> some View {
      Color.clear.modifier(CommerceReviewSuppression(presented: presented, manager: manager))
    }
    let host = UIHostingController(rootView: content(presented: false))
    window.addSubview(host.view)
    defer { host.view.removeFromSuperview() }
    host.view.layoutIfNeeded()
    var cancelled = false
    #expect(manager.reserve(in: scene, onEnd: { cancelled = true }))
    host.rootView = content(presented: true)
    host.view.layoutIfNeeded()
    #expect(cancelled)
    host.rootView = content(presented: false)
    host.view.layoutIfNeeded()
    #expect(!manager.reserve(in: scene))
    manager.appEnteredBackground()
    #expect(manager.reserve(in: scene))
  }

  private final class ScrollEvent: UIEvent {
    override var type: UIEvent.EventType { .scroll }
  }

  @Test func windowRejectsIndirectInputAndCancelsThePendingReview() throws {
    defer { defaults.removePersistentDomain(forName: suite) }
    let windows = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }
    let window = try #require(windows.first)
    defaults.set(["2025-01-01", "2025-01-02", "2025-01-03"], forKey: "review_activity_days")
    var events: [AnalyticsManager.Event] = []
    let manager = ReviewRequestManager(defaults: defaults, version: "1", track: { events.append($0) })
    let review = CalendarReview(manager: manager)
    let host = UIHostingController(rootView: CalendarReview.Observer(review: review))
    window.addSubview(host.view)
    defer { host.view.removeFromSuperview() }
    host.view.layoutIfNeeded()
    review.doodleSaved()
    #expect(events == [.reviewEligible])
    let pans = window.gestureRecognizers?.compactMap { $0 as? UIPanGestureRecognizer } ?? []
    let pan = try #require(pans.first { $0.delegate === review })
    #expect(pan.allowedScrollTypesMask.contains(.continuous))
    #expect(pan.allowedScrollTypesMask.contains(.discrete))
    #expect(!pan.cancelsTouchesInView)
    #expect(pan.delegate?.gestureRecognizer?(pan, shouldReceive: ScrollEvent()) == false)
    #expect(pan.view == nil)
    review.doodleSaved()
    #expect(events == [.reviewEligible, .reviewEligible])
    review.gridPhaseChanged(.idle, .interacting)
    #expect(pan.view == nil)
    review.doodleSaved()
    #expect(events.count == 2)
    review.gridPhaseChanged(.interacting, .idle)
    review.doodleSaved()
    #expect(events.count == 3)
    review.cancel()
    #expect(defaults.object(forKey: "review_last_attempt") == nil)
  }
}
