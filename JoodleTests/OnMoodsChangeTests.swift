import SwiftData
import SwiftUI
import Testing
@testable import Joodle

@MainActor
struct OnMoodsChangeTests {
  @Test func aMoodWrittenOrClearedByAnotherContextRunsTheAction() async throws {
    let config = ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
    let container = try ModelContainer(for: DayEntry.self, DayMood.self, configurations: config)
    var changes = 0
    let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
    let window = UIWindow(windowScene: scene)
    window.rootViewController = UIHostingController(
      rootView: Color.clear.onMoodsChange { changes += 1 }.modelContainer(container))
    window.isHidden = false
    defer { window.isHidden = true }
    func waitForChanges(_ count: Int) async throws {
      for _ in 0..<200 where changes < count { try await Task.sleep(for: .milliseconds(50)) }
      #expect(changes == count)
    }
    try await Task.sleep(for: .milliseconds(200))
    #expect(changes == 0)

    let other = ModelContext(container)
    let day = CalendarDate(year: 2026, month: 3, day: 14)
    try DayMood.save(.good, on: day, in: other)
    try await waitForChanges(1)
    try DayMood.save(nil, on: day, in: other)
    try await waitForChanges(2)
  }

  @Test func theFirstYearFollowsAMoodThatArrivesWhileTheScreenIsOpen() async throws {
    let config = ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
    let container = try ModelContainer(for: DayEntry.self, DayMood.self, configurations: config)
    let other = ModelContext(container)
    try DayMood.save(.good, on: CalendarDate(year: 2025, month: 3, day: 14), in: other)
    var year = 2026
    let host = try HostedView(
      Color.clear.tracksEarliestYear(Binding { year } set: { year = $0 }).modelContainer(container),
      size: CGSize(width: 100, height: 100))
    defer { host.close() }
    func waitForYear(_ expected: Int) async throws {
      for _ in 0..<200 where year != expected { try await Task.sleep(for: .milliseconds(50)) }
      #expect(year == expected)
    }
    try await waitForYear(2025)

    try DayMood.save(.low, on: CalendarDate(year: 2024, month: 3, day: 14), in: other)
    try await waitForYear(2024)
  }

  @Test func theFirstYearStaysWhenItsOnlyMoodIsClearedWhileTheScreenIsOpen() async throws {
    let config = ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
    let container = try ModelContainer(for: DayEntry.self, DayMood.self, configurations: config)
    let other = ModelContext(container)
    let oldestDay = CalendarDate(year: 2022, month: 3, day: 14)
    try DayMood.save(.good, on: oldestDay, in: other)
    try DayMood.save(.good, on: CalendarDate(year: 2025, month: 3, day: 14), in: other)
    var year = 2026
    var changes = 0
    let host = try HostedView(
      Color.clear.tracksEarliestYear(Binding { year } set: { year = $0 }).onMoodsChange { changes += 1 }
        .modelContainer(container),
      size: CGSize(width: 100, height: 100))
    defer { host.close() }
    func wait(until condition: () -> Bool) async throws {
      for _ in 0..<200 where !condition() { try await Task.sleep(for: .milliseconds(50)) }
      #expect(condition())
    }
    try await wait { year == 2022 }

    try DayMood.save(nil, on: oldestDay, in: other)
    try await wait { changes == 1 }
    try await Task.sleep(for: .milliseconds(200))
    #expect(year == 2022)
  }
}
