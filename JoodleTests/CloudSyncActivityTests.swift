import CoreData
import Foundation
import Testing
@testable import Joodle

final class CloudSyncActivityTests {
  private let suite = UUID().uuidString
  private let defaults: UserDefaults
  private var activity: CloudSyncActivity
  private let now = Date.now

  init() throws {
    defaults = try #require(UserDefaults(suiteName: suite))
    activity = CloudSyncActivity(defaults: defaults)
  }

  deinit { defaults.removePersistentDomain(forName: suite) }

  @Test func syncAndPhotoCleanupRequireSuccessWithoutAnError() {
    #expect(!CloudSyncActivity.wasSuccessful(true, error: URLError(.timedOut)))
    #expect(!CloudSyncActivity.wasSuccessful(false, error: nil))
    #expect(CloudSyncActivity.wasSuccessful(true, error: nil))
  }

  @Test(arguments: [CloudSyncActivity.EventType.import, .export, .setup])
  func onlyTheSameKindOfSuccessClearsAFailure(type: CloudSyncActivity.EventType) {
    let failed = activity.record(UUID(), type: type, startDate: now, endDate: now, succeeded: false)
    #expect(failed.updateWidgets == (type == .import))
    #expect(!failed.checkBackup)
    #expect(activity.hasFailed)
    #expect(!CloudSyncActivity(defaults: defaults).hasFailed)
    #expect(activity.lastObservedImport == nil)
    #expect(activity.lastObservedExport == nil)

    let other: CloudSyncActivity.EventType = type == .import ? .export : .import
    _ = activity.record(UUID(), type: other, startDate: now, endDate: now, succeeded: true)
    #expect(activity.hasFailed)
    let success = activity.record(UUID(), type: type, startDate: now, endDate: now, succeeded: true)
    #expect(success.updateWidgets == (type == .import))
    #expect(success.checkBackup == (type == .import))
    #expect(!activity.hasFailed)
    #expect(!activity.initialSyncImportCompleted)
    #expect(activity.lastObservedImport == now)
    #expect(activity.lastObservedExport == (type == .setup ? nil : now))
  }

  @Test func aFailedImportLeavesTheInitialSyncUnfinished() {
    activity.isInitialSync = true
    _ = activity.record(UUID(), type: .import, startDate: now, endDate: now, succeeded: false)
    #expect(activity.isInitialSync)
    #expect(!activity.initialSyncImportCompleted)
    _ = activity.record(UUID(), type: .import, startDate: now, endDate: now, succeeded: true)
    #expect(!activity.isInitialSync)
    #expect(activity.initialSyncImportCompleted)
  }

  @Test func switchingOffHidesSyncWithoutEndingBackgroundWork() {
    let first = UUID(), second = UUID()
    activity.waitingForSync = true
    #expect(activity.isSyncing(enabled: true))
    #expect(activity.showsSyncProgress(enabled: true))
    #expect(!activity.showsSyncProgress(enabled: false))
    #expect(!activity.isSyncing(enabled: false))
    _ = activity.record(first, type: .setup, startDate: now, endDate: nil, succeeded: false)
    _ = activity.record(second, type: .export, startDate: now, endDate: nil, succeeded: false)
    _ = activity.record(first, type: .setup, startDate: now, endDate: now, succeeded: false)
    #expect(!activity.waitingForSync)
    #expect(activity.hasActiveEvents)
    #expect(!activity.showsSyncProgress(enabled: true))
    #expect(!activity.isSyncing(enabled: false))
    #expect(activity.isSyncing(enabled: true))
    #expect(defaults.object(forKey: CloudSyncActivity.unfinishedImportKey) == nil)
    _ = activity.record(second, type: .export, startDate: now, endDate: now, succeeded: true)
    #expect(!activity.hasActiveEvents)
    #expect(!activity.isSyncing(enabled: true))
  }

  @Test func onlyTheLastSuccessfulImportReleasesTheBackup() {
    let first = UUID(), second = UUID()
    let start = activity.record(first, type: .import, startDate: now, endDate: nil, succeeded: false)
    #expect(!start.updateWidgets && !start.checkBackup)
    _ = activity.record(second, type: .import, startDate: now.addingTimeInterval(1), endDate: nil, succeeded: false)
    let partial = activity.record(first, type: .import, startDate: now, endDate: now, succeeded: true)
    #expect(partial.updateWidgets && !partial.checkBackup)
    #expect(defaults.object(forKey: CloudSyncActivity.unfinishedImportKey) as? Date == now)
    _ = activity.record(UUID(), type: .export, startDate: now, endDate: nil, succeeded: false)
    let last = activity.record(second, type: .import, startDate: now, endDate: now, succeeded: true)
    #expect(last.checkBackup)
    #expect(defaults.object(forKey: CloudSyncActivity.unfinishedImportKey) == nil)
  }

  @Test func onlySwitchingSyncOnClearsTheUnfinishedImport() {
    let preferences = UserPreferences(defaults: defaults)
    _ = activity.record(UUID(), type: .import, startDate: now, endDate: nil, succeeded: false)
    preferences.isCloudSyncEnabled = true
    #expect(activity.shouldWaitForManualBackup(now: now))
    preferences.turnOffCloudSync()
    #expect(activity.shouldWaitForManualBackup(now: now))
    preferences.isCloudSyncEnabled = true
    #expect(!activity.shouldWaitForManualBackup(now: now))
  }
}
