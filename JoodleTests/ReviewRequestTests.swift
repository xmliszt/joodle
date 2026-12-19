import Foundation
import SwiftData
import Testing
@testable import Joodle

@MainActor
struct ReviewRequestTests {
  private let suite = "ReviewRequestTests.\(UUID())"
  private let scene = UUID()
  private let day: TimeInterval = 86_400
  private let start = Date(timeIntervalSince1970: 1_800_000_000)

  private var defaults: UserDefaults { UserDefaults(suiteName: suite)! }

  @Test func normalSaveCountsOnlyChangedPersistedDoodlesOnTheActivityDay() throws {
    defer { defaults.removePersistentDomain(forName: suite) }
    let container = try ModelContainer(
      for: DayEntry.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
    )
    let context = container.mainContext
    let date = CalendarDate(year: 2020, month: 1, day: 2)
    let slot = DayEntry.DrawingSlot(date: date, entry: nil, index: 0)
    let manager = ReviewRequestManager(defaults: defaults, version: "1", now: { start }, track: { _ in })
    var saves = 0
    func saved() {
      saves += 1
      manager.doodleSaved(in: scene)
    }

    let bytes = Data("stroke".utf8)
    let result = try DrawingCanvasView.persistDrawing(onSaved: saved) { try slot.save(bytes, in: context) }
    let persisted = try #require(result)
    #expect(try context.fetch(FetchDescriptor<DayEntry>()).first?.drawingData == bytes)
    #expect(defaults.stringArray(forKey: "review_activity_days") == [CalendarDate.from(start).dateString])
    #expect(saves == 1)
    _ = try DrawingCanvasView.persistDrawing(onSaved: saved) { try persisted.save(bytes, in: context) }
    _ = try DrawingCanvasView.persistDrawing(onSaved: saved) { try persisted.save(nil, in: context) }
    _ = try DrawingCanvasView.persistDrawing(onSaved: nil) { try slot.save(bytes, in: context) }
    #expect(throws: CocoaError.self) {
      _ = try DrawingCanvasView.persistDrawing(onSaved: saved) { throw CocoaError(.fileWriteUnknown) }
    }
    #expect(saves == 1)
  }

  @Test func thirdDistinctDayReservesOnlyTheOriginatingWindowUntilIdle() async throws {
    defer { defaults.removePersistentDomain(forName: suite) }
    var now = start
    var events: [AnalyticsManager.Event] = []
    let manager = ReviewRequestManager(defaults: defaults, version: "1", now: { now }, track: { events.append($0) })
    for offset in [0, 1, 0, 1] {
      now = start.addingTimeInterval(Double(offset) * day)
      manager.doodleSaved(in: scene)
    }
    #expect(events.isEmpty)
    now = start.addingTimeInterval(2 * day)
    manager.doodleSaved(in: scene)
    let other = UUID()
    manager.doodleSaved(in: other)
    manager.calendarReady(in: other, stillReady: { true }) { Issue.record("Wrong scene") }
    manager.cancel(in: other)
    try await Task.sleep(for: .milliseconds(2150))
    #expect(events == [.reviewEligible])
    var requests = 0
    manager.calendarReady(in: scene, stillReady: { true }) { requests += 1 }
    manager.calendarReady(in: scene, stillReady: { true }) { Issue.record("Duplicate request") }
    try await Task.sleep(for: .seconds(1))
    #expect(requests == 0)
    #expect(defaults.object(forKey: "review_last_attempt") == nil)
    try await Task.sleep(for: .milliseconds(1200))
    #expect(requests == 1)
    #expect(events == [.reviewEligible, .reviewRequested])
    now.addTimeInterval(121 * day)
    manager.doodleSaved(in: scene)
    #expect(events.count == 2)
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
    manager.doodleSaved(in: scene, onEnd: { observing = false })
    manager.calendarReady(in: scene, stillReady: { ready }) { Issue.record("Interrupted request") }
    switch reason {
    case "modal": ready = false
    case "background": manager.appEnteredBackground()
    case "paywall":
      manager.suppressForSession()
      manager.doodleSaved(in: scene)
      manager.appEnteredBackground()
    default: manager.cancel(in: scene)
    }
    try await Task.sleep(for: .milliseconds(2200))
    #expect(!observing)
    #expect(store.object(forKey: "review_last_attempt") == nil)
    #expect(events == [.reviewEligible])
    manager.doodleSaved(in: scene)
    #expect(events == [.reviewEligible, .reviewEligible])
  }

  @Test func purchaseOrRestoreSpanningBackgroundSuppressesBothSessions() {
    defer { defaults.removePersistentDomain(forName: suite) }
    var now = start
    let manager = ReviewRequestManager(defaults: defaults, version: "1", now: { now }, track: { _ in })
    manager.storeOperationStarted()
    for _ in 0..<3 {
      #expect(!manager.doodleSaved(in: scene))
      now.addTimeInterval(day)
    }
    manager.appEnteredBackground()
    #expect(!manager.doodleSaved(in: scene))
    manager.storeOperationEnded()
    #expect(!manager.doodleSaved(in: scene))
    manager.appEnteredBackground()
    #expect(manager.doodleSaved(in: scene))
  }

  @Test(arguments: ["has_requested_review_for_10_entries", "has_requested_review_trial_end"])
  func migrateOnceAndRequireBothNewReleaseAnd120Days(flag: String) throws {
    let key = "\(suite).\(flag)"
    let store = try #require(UserDefaults(suiteName: key))
    defer { store.removePersistentDomain(forName: key) }
    store.set(true, forKey: flag)
    store.set(["a", "b", "c"], forKey: "review_activity_days")
    var events: [AnalyticsManager.Event] = []
    func save(version: String, at date: Date) {
      ReviewRequestManager(defaults: store, version: version, now: { date }, track: { events.append($0) })
        .doodleSaved(in: scene)
    }
    save(version: "1", at: start)
    let boundary = start.addingTimeInterval(120 * day)
    save(version: "2", at: boundary.addingTimeInterval(-1))
    save(version: "1", at: boundary)
    #expect(events.isEmpty)
    save(version: "2", at: boundary)
    #expect(events == [.reviewEligible])
    #expect(store.object(forKey: "review_last_attempt") as? Date == start)
  }
}
