import Foundation
import SwiftData
import Testing
@testable import Joodle

/// Moods must never reach the container that syncs the journal.
@MainActor
@Suite(.serialized)
struct MoodStoreTests {
  private let day = CalendarDate(year: 2001, month: 2, day: 3)
  private let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).store")

  private func open() -> ModelContainer {
    MoodStore.openContainer(
      ModelConfiguration("DeviceMoods", schema: Schema([DayMood.self]), url: url, cloudKitDatabase: .none)
    )
  }

  private func journal() throws -> ModelContainer {
    try ModelContainer(for: DayEntry.self, configurations: ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none))
  }

  @Test("keeps only entries in the app's journal container")
  func journalHasOnlyEntries() {
    let container = ModelContainerManager.shared.container
    #expect(container.schema.entities.map(\.name) == ["DayEntry"])
    #expect(container.configurations.map(\.url.lastPathComponent) == ["default.store"])
  }

  @Test("keeps moods in a file of their own that does not sync")
  func moodsHaveTheirOwnFile() throws {
    let container = MoodStore.deviceContainer
    #expect(container.schema.entities.map(\.name) == ["DayMood"])
    #expect(container.configurations.map(\.url.lastPathComponent) == ["DeviceMoods.store"])
    #expect(container.configurations.allSatisfy { $0.cloudKitContainerIdentifier == nil })
  }

  @Test("has a saved mood after the store is opened again")
  func reopens() throws {
    try DayMood.save(.good, on: day, in: ModelContext(open()))
    #expect(try DayMood.current(on: day, in: ModelContext(open()))?.moodRawValue == Mood.good.rawValue)
  }

  @Test("keeps moods for the session, and the file as it is, when the store is damaged")
  func damagedStore() throws {
    let damaged = Data(repeating: 7, count: 8192)
    try damaged.write(to: url)
    let container = open()
    #expect(try DayMood.save(.good, on: day, in: ModelContext(container)))
    #expect(try ModelContext(container).fetchCount(FetchDescriptor<DayMood>()) == 1)
    #expect(try Data(contentsOf: url) == damaged)
  }

  @Test("reads the moods again when another context saves one")
  func followsSaves() async throws {
    let container = open()
    let store = MoodStore(container: container)
    #expect(store.moodsByDate.isEmpty)
    try DayMood.save(.good, on: day, in: ModelContext(container))
    for _ in 0..<100 where store.moodsByDate.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
    #expect(store.moodsByDate == [day.dateString: .good])
  }

  @Test("restores a backed-up mood to the mood store, not the journal")
  func restoresToTheMoodStore() throws {
    let journal = try journal()
    let moods = ModelContext(journal.moodContainer)
    #expect(journal.moodContainer === MoodStore.deviceContainer)
    defer {
      try? moods.delete(model: DayMood.self, where: #Predicate { $0.dateString == "2001-02-03" })
      try? moods.save()
    }
    let backup = try BackupManager.shared.serializeEntries(
      [DayEntry(body: "A note", calendarDate: day)],
      moods: [DayMood(calendarDate: day, moodRawValue: Mood.low.rawValue, updatedAt: Date(timeIntervalSince1970: 1_000_000_000))]
    )
    try backup.write(to: url)
    #expect(try BackupManager.shared.restoreBackup(from: url, into: journal) == 1)
    #expect(try DayMood.current(on: day, in: moods)?.moodRawValue == Mood.low.rawValue)
  }

  @Test("gives the share cards the moods from the mood store")
  func shareCardsReadTheMoodStore() throws {
    let journal = try journal()
    let moods = ModelContext(journal.moodContainer)
    defer {
      try? moods.delete(model: DayMood.self, where: #Predicate { $0.dateString == "2001-02-03" })
      try? moods.save()
    }
    try DayMood.save(.low, on: day, in: moods)
    #expect(ShareCardRenderer.shared.loadMoods(from: journal.mainContext)[day.dateString] == .low)
  }
}
