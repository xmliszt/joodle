import Foundation
import BackgroundTasks
import SwiftData

/// Schedules periodic iCloud Drive backups using BGProcessingTask.
@available(iOS 13.0, *)
final class BackupScheduler {
  static let shared = BackupScheduler()
  private init() {}

  static let taskIdentifier = "dev.liyuxuan.joodle.backup"
  static let autoBackupEnabledKey = "autoBackupEnabled"
  static let lastAutoBackupAtKey = "lastAutoBackupAt"
  static let intervalSeconds: TimeInterval = 60 * 60 * 24

  private var isAutoBackupEnabled: Bool {
    let defaults = UserDefaults.standard
    if defaults.object(forKey: Self.autoBackupEnabledKey) == nil {
      return true
    }
    return defaults.bool(forKey: Self.autoBackupEnabledKey)
  }

  func cancelScheduledBackup() {
    BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.taskIdentifier)
  }

  /// Register the BGTask handler. Must be called before app finishes launching.
  func register() {
    BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.taskIdentifier, using: nil) { [weak self] task in
      guard let processingTask = task as? BGProcessingTask else {
        task.setTaskCompleted(success: false)
        return
      }
      self?.handle(task: processingTask)
    }
  }

  /// Schedule the next backup. Calling this when a request is already
  /// pending replaces it, which is fine.
  func schedulePeriodicBackup() {
    guard isAutoBackupEnabled else {
      cancelScheduledBackup()
      return
    }
    let request = BGProcessingTaskRequest(identifier: Self.taskIdentifier)
    request.earliestBeginDate = Date(timeIntervalSinceNow: Self.intervalSeconds)
    request.requiresNetworkConnectivity = true
    request.requiresExternalPower = false
    do {
      try BGTaskScheduler.shared.submit(request)
    } catch {
      print("BackupScheduler: failed to submit BGProcessingTask: \(error)")
    }
  }

  private static let lastCleanupKey = "lastBackupPhotoCleanup"

  func runBackupIfOverdue() {
    Task(priority: .utility) {
      do {
        try await BackupManager.withBackgroundTime("CheckBackups") { try await self.runDailyCheck() }
      } catch {
        print("BackupScheduler: foreground catch-up backup failed: \(error)")
      }
    }
  }

  func runDailyCheck(
    defaults: UserDefaults = .standard, now: Date = .now,
    directory: (Bool) throws -> URL = BackupManager.shared.iCloudBackupsDirectory,
    backup: (URL) async throws -> Bool = BackupScheduler.writeBackup
  ) async throws {
    let enabled = defaults.object(forKey: Self.autoBackupEnabledKey) as? Bool ?? true
    let key = enabled ? Self.lastAutoBackupAtKey : Self.lastCleanupKey
    let last = defaults.double(forKey: key)
    if last > 0, now.timeIntervalSince1970 - last < Self.intervalSeconds { return }
    try Task.checkCancellation()
    if enabled {
      guard try await backup(directory(true)) else { return }
    } else {
      try BackupManager.shared.cleanPhotos(in: directory(false), now: now)
    }
    try Task.checkCancellation()
    defaults.set(now.timeIntervalSince1970, forKey: key)
  }

  private static func writeBackup(to directory: URL) async throws -> Bool {
    guard await !CloudSyncManager.shared.isSyncing else { throw CancellationError() }
    try Task.checkCancellation()
    let context = ModelContext(ModelContainerManager.shared.container)
    let result = try BackupManager.shared.writeBackup(
      context.fetch(FetchDescriptor<DayEntry>()), moods: context.fetch(FetchDescriptor<DayMood>()), to: directory)
    return result != nil
  }

  private func handle(task: BGProcessingTask) {
    schedulePeriodicBackup()
    let work = Task.detached(priority: .utility) {
      do {
        try await self.runDailyCheck()
        task.setTaskCompleted(success: true)
      } catch {
        task.setTaskCompleted(success: false)
      }
    }
    task.expirationHandler = { work.cancel() }
  }
}
