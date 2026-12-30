//
//  BackupManagerMoodTests.swift
//  JoodleTests
//

import Foundation
import SwiftData
import Testing

@testable import Joodle

struct BackupManagerMoodTests {
  /// A backup row as a version without moods reads it. `body` and `createdAt`
  /// are the fields it cannot do without.
  private struct RowWithoutMood: Decodable {
    let body: String
    let createdAt: Date
    let dateString: String?
    let drawingData: Data?
  }

  private let day = CalendarDate(year: 2026, month: 3, day: 14)
  private let otherDay = CalendarDate(year: 2026, month: 3, day: 15)

  private func makeContext() throws -> ModelContext {
    let config = ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
    return ModelContext(try ModelContainer(for: DayEntry.self, DayMood.self, configurations: config))
  }

  private func makeMood(_ moodRawValue: String, on date: CalendarDate, updatedAtSeconds: TimeInterval) -> DayMood {
    DayMood(
      calendarDate: date, moodRawValue: moodRawValue, updatedAt: Date(timeIntervalSince1970: updatedAtSeconds))
  }

  @discardableResult
  private func restore(_ data: Data, into context: ModelContext) throws -> BackupManager.RestoreResult {
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("joodle-mood-backup-test-\(UUID().uuidString).json")
    try data.write(to: url, options: .atomic)
    defer { try? FileManager.default.removeItem(at: url) }
    try context.save()
    let plan = try BackupManager.shared.prepareRestore(from: url, into: context.container)
    return try BackupManager.shared.restoreBackup(plan, into: context.container)
  }

  /// Return the moods as "date mood seconds", read through a new context.
  private func storedMoods(in container: ModelContainer) throws -> [String] {
    try ModelContext(container).fetch(FetchDescriptor<DayMood>())
      .map { "\($0.dateString) \($0.moodRawValue) \(Int($0.updatedAt.timeIntervalSince1970))" }
      .sorted()
  }

  @Test func moodsSurviveARoundTripAndAddNoEmptyEntries() throws {
    let data = try BackupManager.shared.serializeEntries(
      [DayEntry(body: "note", calendarDate: day)],
      moods: [
        makeMood("low", on: day, updatedAtSeconds: 50),
        makeMood("great", on: day, updatedAtSeconds: 100),
        makeMood("ecstatic", on: otherDay, updatedAtSeconds: 200),
      ])
    let context = try makeContext()
    #expect(try restore(data, into: context) == .init(entryCount: 1, hasOnlyMoods: false))
    #expect(try storedMoods(in: context.container) == ["2026-03-14 great 100", "2026-03-15 ecstatic 200"])
    #expect(try ModelContext(context.container).fetch(FetchDescriptor<DayEntry>()).map(\.dateString) == ["2026-03-14"])
  }

  @Test func aVersionWithoutMoodsReadsEveryRow() throws {
    let data = try BackupManager.shared.serializeEntries(
      [DayEntry(body: "note", calendarDate: day, drawingData: Data("ink".utf8))],
      moods: [
        makeMood("good", on: day, updatedAtSeconds: 100), makeMood("low", on: otherDay, updatedAtSeconds: 100),
      ])
    let rows = try JSONDecoder().decode([RowWithoutMood].self, from: data)
    #expect(rows.map(\.dateString) == ["2026-03-14", "2026-03-15"])
    #expect(rows.map(\.body) == ["note", ""])
    #expect(rows.map(\.drawingData) == [Data("ink".utf8), nil])
  }

  @Test func anEntryWithoutADateStringSharesTheRowWithItsMood() throws {
    let entry = DayEntry(body: "note", calendarDate: day)
    entry.dateString = ""
    entry.createdAt = day.displayDate
    let data = try BackupManager.shared.serializeEntries(
      [entry], moods: [makeMood("good", on: day, updatedAtSeconds: 100)])
    #expect(try JSONDecoder().decode([DayEntryDTO].self, from: data).map(\.mood) == ["good"])
  }

  @Test func aBackupWithoutMoodsKeepsTheCurrentOnes() throws {
    let context = try makeContext()
    context.insert(makeMood("good", on: day, updatedAtSeconds: 100))
    let data = try BackupManager.shared.serializeEntries([DayEntry(body: "note", calendarDate: day)], moods: [])
    try restore(data, into: context)
    #expect(try storedMoods(in: context.container) == ["2026-03-14 good 100"])
  }

  @Test(arguments: [("note", ["2026-03-15"]), ("", ["2026-03-14"])])
  func aBackupReplacesTheJournalOnlyIfItHasContent(backedUpNote: String, kept: [String]) throws {
    let context = try makeContext()
    context.insert(DayEntry(body: "current", calendarDate: day))
    let data = try BackupManager.shared.serializeEntries(
      [DayEntry(body: backedUpNote, calendarDate: otherDay)],
      moods: [makeMood("good", on: otherDay, updatedAtSeconds: 100)])
    #expect(try restore(data, into: context) == .init(
      entryCount: backedUpNote.isEmpty ? 0 : 1, hasOnlyMoods: backedUpNote.isEmpty))
    #expect(try ModelContext(context.container).fetch(FetchDescriptor<DayEntry>()).map(\.dateString) == kept)
    #expect(try storedMoods(in: context.container) == ["2026-03-15 good 100"])
  }

  /// Return the names of the files that a version without moods offers to
  /// restore. Such a file replaces the whole journal there.
  private func namesOfferedWithoutMoods(in directory: URL) throws -> [String] {
    try FileManager.default.contentsOfDirectory(atPath: directory.path)
      .filter { $0.hasPrefix("Joodle_Data_Backup_") }
      .sorted()
  }

  private func makeBackupsDirectory() throws -> URL {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("BackupManagerMoodTests-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return directory
  }

  @Test(arguments: [(nil, nil, true), ("", nil, true), ("note", nil, false), ("", "ink", false)] as [(String?, String?, Bool)])
  func aVersionWithoutMoodsIsNotOfferedABackupWithoutContent(note: String?, drawing: String?, isHidden: Bool) throws {
    let directory = try makeBackupsDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    let entries = note.map {
      [DayEntry(body: $0, calendarDate: day, drawingData: drawing.map { Data($0.utf8) })]
    } ?? []
    let backup = try #require(try BackupManager.shared.writeBackup(
      entries, moods: [makeMood("good", on: otherDay, updatedAtSeconds: 100)], to: directory))
    #expect(try namesOfferedWithoutMoods(in: directory).isEmpty == isHidden)
    #expect(try BackupManager.shared.listBackups(in: directory).map(\.url.lastPathComponent) == [backup.url.lastPathComponent])
  }

  @Test func backupsWithoutContentRemoveOnlyOlderOnesOfTheirKind() throws {
    let directory = try makeBackupsDirectory()
    defer { try? FileManager.default.removeItem(at: directory) }
    func write(_ entries: [DayEntry], atSeconds seconds: Int) throws {
      let now = Date(timeIntervalSince1970: TimeInterval(seconds))
      let url = try #require(try BackupManager.shared.writeBackup(entries, moods: [], to: directory, now: now)).url
      try FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: url.path)
    }
    try write([DayEntry(body: "note", calendarDate: day)], atSeconds: 1)
    for seconds in 2...10 { try write([], atSeconds: seconds) }
    #expect(try BackupManager.shared.listBackups(in: directory).map(\.url.lastPathComponent) ==
      (4...10).reversed().map { "Joodle_Moods_Backup_\($0).json" } + ["Joodle_Data_Backup_1.json"])
  }

  @Test func anEmptyBackupHasNoMoodsToReport() throws {
    let data = try BackupManager.shared.serializeEntries([], moods: [])
    #expect(try restore(data, into: makeContext()) == .init(entryCount: 0, hasOnlyMoods: false))
  }

  @Test(arguments: [
    (current: (mood: "good", seconds: 200.0), backedUp: (mood: "low", seconds: 100.0), kept: "2026-03-14 good 200"),
    (current: (mood: "good", seconds: 100.0), backedUp: (mood: "low", seconds: 200.0), kept: "2026-03-14 low 200"),
    // At the same time a cleared mood wins, and otherwise the larger raw value.
    (current: (mood: "good", seconds: 100.0), backedUp: (mood: "low", seconds: 100.0), kept: "2026-03-14 low 100"),
    (current: (mood: "good", seconds: 100.0), backedUp: (mood: "", seconds: 100.0), kept: "2026-03-14  100"),
  ])
  func restoreKeepsTheNewerMoodInOneRecord(
    current: (mood: String, seconds: Double), backedUp: (mood: String, seconds: Double), kept: String
  ) throws {
    let context = try makeContext()
    context.insert(makeMood(current.mood, on: day, updatedAtSeconds: current.seconds))
    let data = try BackupManager.shared.serializeEntries(
      [], moods: [makeMood(backedUp.mood, on: day, updatedAtSeconds: backedUp.seconds)])
    try restore(data, into: context)
    #expect(try storedMoods(in: context.container) == [kept])
  }

  @Test func twoRowsForOneDateRestoreOneMood() throws {
    let data = try BackupManager.shared.serializeEntries(
      [DayEntry(body: "a", calendarDate: day), DayEntry(body: "b", calendarDate: day)],
      moods: [makeMood("good", on: day, updatedAtSeconds: 100)])
    let context = try makeContext()
    try restore(data, into: context)
    #expect(try storedMoods(in: context.container) == ["2026-03-14 good 100"])
  }
}
