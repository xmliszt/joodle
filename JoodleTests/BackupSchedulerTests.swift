import Foundation
import os
import Testing
@testable import Joodle

final class BackupSchedulerTests {
  private let suite = UUID().uuidString
  private let defaults: UserDefaults
  private let scheduler = BackupScheduler.shared
  private let writes = OSAllocatedUnfairLock(initialState: 0)
  private let now = Date(timeIntervalSince1970: 1_800_000_000)
  private var activity: CloudSyncActivity

  init() throws {
    defaults = try #require(UserDefaults(suiteName: suite))
    activity = CloudSyncActivity(defaults: defaults)
  }

  deinit { defaults.removePersistentDomain(forName: suite) }

  private func check(at date: Date) async throws {
    try await scheduler.runDailyCheck(defaults: defaults, now: date, directory: { _ in .temporaryDirectory }, backup: { _ in
      self.writes.withLock { $0 += 1 }
      return true
    })
  }

  @Test func aSuccessfulRetryWritesTheOverdueBackupInTheSameVisit() async throws {
    defaults.set(now.timeIntervalSince1970 - 86400, forKey: BackupScheduler.lastAutoBackupAtKey)
    let first = UUID(), retry = UUID()
    _ = activity.record(first, type: .import, startDate: now, endDate: nil, succeeded: false)
    _ = activity.record(first, type: .import, startDate: now, endDate: now, succeeded: false)
    activity = CloudSyncActivity(defaults: defaults)
    try await check(at: now)
    #expect(writes.withLock { $0 } == 0)
    _ = activity.record(retry, type: .import, startDate: now, endDate: nil, succeeded: false)
    let result = activity.record(retry, type: .import, startDate: now, endDate: now, succeeded: true)
    if result.checkBackup { try await check(at: now) }
    #expect(writes.withLock { $0 } == 1)
  }

  @Test func aColdStartWaitsForAnInterruptedFirstImportBeforeAnyNewEvent() async throws {
    try await check(at: now)
    _ = activity.record(UUID(), type: .import, startDate: now, endDate: nil, succeeded: false)
    activity = CloudSyncActivity(defaults: defaults)
    #expect(!activity.hasActiveEvents)
    let nextVisit = now.addingTimeInterval(25 * 3600)
    #expect(!activity.shouldWaitForManualBackup(now: now))
    try await check(at: nextVisit)
    #expect(writes.withLock { $0 } == 0)
    try await check(at: now.addingTimeInterval(7 * 86400 - 1))
    #expect(writes.withLock { $0 } == 0)
    try await check(at: now.addingTimeInterval(7 * 86400))
    #expect(writes.withLock { $0 } == 1)
  }

  @Test func theFirstBackupWaitsADayEvenBetweenSuccessfulImportParts() async throws {
    try await check(at: now)
    let id = UUID()
    _ = activity.record(id, type: .import, startDate: now, endDate: nil, succeeded: false)
    let end = now.addingTimeInterval(1)
    let result = activity.record(id, type: .import, startDate: now, endDate: end, succeeded: true)
    #expect(result.checkBackup)
    try await check(at: end)
    try await check(at: now.addingTimeInterval(86399))
    #expect(defaults.object(forKey: BackupScheduler.lastAutoBackupAtKey) == nil)
    #expect(writes.withLock { $0 } == 0)
    try await check(at: now.addingTimeInterval(86400))
    #expect(writes.withLock { $0 } == 1)
  }

  @Test(arguments: [false, true])
  func anUnfinishedImportDelaysManualAndAutomaticBackupsForOneAnd24Hours(relaunch: Bool) async throws {
    defaults.set(now.timeIntervalSince1970 - 86400, forKey: BackupScheduler.lastAutoBackupAtKey)
    _ = activity.record(UUID(), type: .import, startDate: now, endDate: nil, succeeded: false)
    if relaunch {
      activity = CloudSyncActivity(defaults: defaults)
      _ = activity.record(UUID(), type: .import, startDate: now.addingTimeInterval(60), endDate: nil, succeeded: false)
    }
    #expect(activity.shouldWaitForManualBackup(now: now.addingTimeInterval(3599)))
    #expect(!activity.shouldWaitForManualBackup(now: now.addingTimeInterval(3600)))
    try await check(at: now.addingTimeInterval(86399))
    #expect(writes.withLock { $0 } == 0)
    try await check(at: now.addingTimeInterval(86400))
    #expect(writes.withLock { $0 } == 1)
  }

  @Test func aFutureImportDateBlocksNeitherBackupAndTheNextImportReplacesIt() async throws {
    defaults.set(now.timeIntervalSince1970 - 86400, forKey: BackupScheduler.lastAutoBackupAtKey)
    let ahead = now.addingTimeInterval(2 * 86400)
    _ = activity.record(UUID(), type: .import, startDate: ahead, endDate: nil, succeeded: false)
    #expect(!activity.shouldWaitForManualBackup(now: now))
    try await check(at: now)
    #expect(writes.withLock { $0 } == 1)
    _ = activity.record(UUID(), type: .import, startDate: now, endDate: nil, succeeded: false)
    #expect(activity.shouldWaitForManualBackup(now: now))
  }

  @Test func anImportStartingWhileTheBackupFolderOpensDelaysTheBackup() async throws {
    defaults.set(1.0, forKey: BackupScheduler.lastAutoBackupAtKey)
    try await scheduler.runDailyCheck(defaults: defaults, directory: { _ in
      _ = self.activity.record(UUID(), type: .import, startDate: .now, endDate: nil, succeeded: false)
      return .temporaryDirectory
    }, backup: { _ in
      Issue.record("Backed up during an import")
      return true
    })
    #expect(activity.hasActiveEvents)
  }

  @Test func twoColdStartChecksWriteOneDueBackup() async throws {
    defaults.set(now.timeIntervalSince1970 - 86400, forKey: BackupScheduler.lastAutoBackupAtKey)
    async let first: Void = check(at: now)
    async let second: Void = check(at: now)
    _ = try await (first, second)
    #expect(writes.withLock { $0 } == 1)
  }

  @Test func movingTheClockBackRestartsTheFirstDay() async throws {
    try await check(at: now)
    let earlier = now.addingTimeInterval(-60)
    try await check(at: earlier)
    #expect(writes.withLock { $0 } == 0)
    #expect(scheduler.nextBackupDate(in: defaults, now: now) == earlier.addingTimeInterval(86400))
  }

  @Test func onlyASuccessfulSaveReplacesTheOverdueRequest() async throws {
    defaults.set(now.timeIntervalSince1970 - 86400, forKey: BackupScheduler.lastAutoBackupAtKey)
    var requests: [Date] = []
    for success in [false, true, true] {
      try await scheduler.runDailyCheck(defaults: defaults, now: now, directory: { _ in .temporaryDirectory },
        onBackup: { requests.append(self.scheduler.nextBackupDate(in: self.defaults, now: self.now)) },
        backup: { _ in success })
    }
    #expect(requests == [now.addingTimeInterval(86400)])
  }

  @Test func nextBackupDateUsesTheFirstCheckLastBackupOrBackgroundRun() {
    let tomorrow = now.addingTimeInterval(86400)
    #expect(scheduler.nextBackupDate(in: defaults, now: now) == tomorrow)
    #expect(scheduler.nextBackupDate(in: defaults, now: now.addingTimeInterval(60)) == tomorrow)
    defaults.set(now.timeIntervalSince1970 - 3600, forKey: BackupScheduler.lastAutoBackupAtKey)
    #expect(scheduler.nextBackupDate(in: defaults, now: now) == tomorrow.addingTimeInterval(-3600))
    #expect(scheduler.nextBackupDate(in: defaults, now: tomorrow) == tomorrow)
    #expect(scheduler.nextBackupDate(in: defaults, now: now, afterRun: true) == tomorrow)
  }
}
