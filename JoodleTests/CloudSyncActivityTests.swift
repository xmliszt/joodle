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

  @Test(arguments: [NSPersistentCloudKitContainer.EventType.import, .export])
  func aSuccessfulEventClearsTheFailureInItsDirection(type: NSPersistentCloudKitContainer.EventType) {
    activity.finish(UUID(), type: type, at: now, succeeded: false)
    #expect(activity.hasFailed)
    #expect(activity.canBackUp(now: now) == (type == .export))
    activity.finish(UUID(), type: type, at: now, succeeded: true)
    #expect(!activity.hasFailed)
    #expect(activity.canBackUp(now: now))
    #expect(!CloudSyncActivity(defaults: defaults).hasFailed)
  }

  @Test func finishingOneEventKeepsTheOthersActive() {
    let first = UUID(), second = UUID()
    activity.waitingForSync = true
    #expect(activity.isSyncing)
    activity.inFlightCloudKitEvents = [first: .setup, second: .import]
    activity.finish(first, type: .setup, at: now, succeeded: false)
    #expect(!activity.waitingForSync)
    #expect(!activity.hasFailed)
    #expect(activity.isSyncing)
    #expect(!activity.canBackUp(now: now))
    activity.finish(second, type: .import, at: now, succeeded: true)
    #expect(!activity.isSyncing)
    #expect(activity.canBackUp(now: now))
  }

  @Test func anExportKeepsSyncActiveWithoutDelayingTheBackup() {
    let id = UUID()
    activity.inFlightCloudKitEvents[id] = .export
    activity.finish(UUID(), type: .import, at: now, succeeded: true)
    #expect(activity.isSyncing)
    #expect(activity.canBackUp(now: now))
    activity.finish(id, type: .export, at: now, succeeded: false)
    activity.finish(UUID(), type: .setup, at: now, succeeded: true)
    #expect(activity.hasFailed)
  }

  @Test func aManualBackupWaitsOnlyForRunningImports() {
    activity.waitingForSync = true
    #expect(!activity.isImporting)
    let id = UUID()
    activity.inFlightCloudKitEvents = [UUID(): .setup, UUID(): .export, id: .import]
    #expect(activity.isImporting)
    activity.finish(id, type: .import, at: now, succeeded: false)
    #expect(!activity.isImporting)
    #expect(!activity.canBackUp(now: now))
  }

  @Test func repeatedFailuresWaitOneDayFromTheFirstFailureEvenAcrossLaunches() {
    activity.finish(UUID(), type: .import, at: now, succeeded: false)
    activity.finish(UUID(), type: .export, at: now, succeeded: true)
    #expect(!activity.canBackUp(now: now))
    activity = CloudSyncActivity(defaults: defaults)
    #expect(!activity.canBackUp(now: now.addingTimeInterval(86399)))
    activity.finish(UUID(), type: .import, at: now.addingTimeInterval(86399), succeeded: false)
    #expect(activity.canBackUp(now: now.addingTimeInterval(86400)))
  }
}
