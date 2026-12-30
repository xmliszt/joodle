import SwiftData
import SwiftUI
import Testing

@testable import Joodle

@MainActor
struct DrawnDayCounterTests {
  private struct Days: View {
    @Query var entries: [DayEntry]
    var body: some View { DrawnDayCounter(entries: entries) }
  }

  @Test func aDrawingThatAnotherContextAddsToANoteRaisesTheCount() async throws {
    let store = try ModelContainer(
      for: DayEntry.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
    let manager = TrialOfferManager.shared
    let before = manager.lastKnownDoodleCount
    defer { manager.updateDoodleCount(before) }
    store.mainContext.insert(DayEntry(body: "", calendarDate: "2026-12-30", drawingData: Data([1])))
    store.mainContext.insert(DayEntry(body: "note", calendarDate: "2026-12-31"))
    try store.mainContext.save()
    let host = try HostedView(Days().modelContainer(store), size: CGSize(width: 20, height: 20))
    defer { host.close() }
    try await Task.sleep(for: .milliseconds(300))
    #expect(manager.lastKnownDoodleCount == 1)

    let other = ModelContext(store)
    let note = try #require(try DayEntry.records(on: "2026-12-31", in: other).first)
    note.drawingData = Data([1])
    try other.save()
    try await Task.sleep(for: .milliseconds(500))
    #expect(manager.lastKnownDoodleCount == 2)
  }
}
