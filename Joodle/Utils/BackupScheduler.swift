import Foundation
import BackgroundTasks
import SwiftData

/// Schedules periodic iCloud Drive backups using BGProcessingTask.
@available(iOS 13.0, *)
actor BackupScheduler {
  static let shared = BackupScheduler()
  private init() {}

  static let taskIdentifier = "dev.liyuxuan.joodle.backup"
  static let autoBackupEnabledKey = "autoBackupEnabled"
  static let lastAutoBackupAtKey = "lastAutoBackupAt"
  static let intervalSeconds: TimeInterval = 60 * 60 * 24

  private nonisolated func isAutoBackupEnabled(in defaults: UserDefaults) -> Bool {
    defaults.object(forKey: Self.autoBackupEnabledKey) as? Bool ?? true
  }

  nonisolated func cancelScheduledBackup() {
    BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.taskIdentifier)
  }

  /// Register the BGTask handler. Must be called before app finishes launching.
  nonisolated func register() {
    BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.taskIdentifier, using: nil) { [weak self] task in
      guard let processingTask = task as? BGProcessingTask else {
        task.setTaskCompleted(success: false)
        return
      }
      self?.handle(task: processingTask)
    }
  }

  nonisolated func nextBackupDate(in defaults: UserDefaults, now: Date, afterRun: Bool = false) -> Date {
    if afterRun { return now.addingTimeInterval(Self.intervalSeconds) }
    let last = defaults.double(forKey: Self.lastAutoBackupAtKey)
    let previous: Date
    if last > 0 {
      previous = Date(timeIntervalSince1970: last)
      if previous > now { return now }
    } else if let first = defaults.object(forKey: "firstBackupCheck") as? Date, first <= now {
      previous = first
    } else {
      defaults.set(now, forKey: "firstBackupCheck")
      previous = now
    }
    return max(now, previous.addingTimeInterval(Self.intervalSeconds))
  }

  nonisolated func schedulePeriodicBackup(afterRun: Bool = false) {
    guard isAutoBackupEnabled(in: .standard) else {
      cancelScheduledBackup()
      return
    }
    let request = BGProcessingTaskRequest(identifier: Self.taskIdentifier)
    request.earliestBeginDate = nextBackupDate(in: .standard, now: .now, afterRun: afterRun)
    request.requiresNetworkConnectivity = true
    request.requiresExternalPower = false
    do {
      try BGTaskScheduler.shared.submit(request)
    } catch {
      print("BackupScheduler: failed to submit BGProcessingTask: \(error)")
    }
  }

  private static let lastCleanupKey = "lastBackupPhotoCleanup"

  nonisolated func runBackupIfOverdue() {
    Task(priority: .utility) {
      do {
        try await BackupManager.withBackgroundTime("CheckBackups") {
          try await self.runDailyCheck(onBackup: { self.schedulePeriodicBackup() })
        }
      } catch {
        print("BackupScheduler: foreground catch-up backup failed: \(error)")
      }
    }
  }

  func runDailyCheck(
    defaults: UserDefaults = .standard, now fixedNow: Date? = nil,
    directory: (Bool) throws -> URL = BackupManager.shared.iCloudBackupsDirectory,
    onBackup: () -> Void = {},
    backup: (URL) throws -> Bool = BackupScheduler.writeBackup
  ) throws {
    let now = fixedNow ?? .now
    try Task.checkCancellation()
    if isAutoBackupEnabled(in: defaults) {
      guard nextBackupDate(in: defaults, now: now) <= now else { return }
      let folder = try directory(true)
      let hasBackup = defaults.double(forKey: Self.lastAutoBackupAtKey) > 0
      let importLimit = hasBackup ? Self.intervalSeconds : 7 * Self.intervalSeconds
      guard !CloudSyncActivity.shouldWaitForImport(in: defaults, now: fixedNow, limit: importLimit),
            try backup(folder) else { return }
      defaults.set(now.timeIntervalSince1970, forKey: Self.lastAutoBackupAtKey)
      onBackup()
    } else {
      let last = defaults.double(forKey: Self.lastCleanupKey)
      if last > 0, (0..<Self.intervalSeconds).contains(now.timeIntervalSince1970 - last) { return }
      try BackupManager.shared.cleanPhotos(in: directory(false), now: now)
      defaults.set(now.timeIntervalSince1970, forKey: Self.lastCleanupKey)
    }
  }

  private static func writeBackup(to directory: URL) throws -> Bool {
    try Task.checkCancellation()
    let context = ModelContext(ModelContainerManager.shared.container)
    let result = try BackupManager.shared.writeBackup(
      context.fetch(FetchDescriptor<DayEntry>()), moods: context.fetch(FetchDescriptor<DayMood>()), to: directory)
    return result != nil
  }

  private nonisolated func handle(task: BGProcessingTask) {
    schedulePeriodicBackup(afterRun: true)
    let work = Task.detached(priority: .utility) {
      do {
        try await BackupManager.perform { try await self.runDailyCheck() }
        task.setTaskCompleted(success: true)
      } catch {
        task.setTaskCompleted(success: false)
      }
    }
    task.expirationHandler = { work.cancel() }
  }
}
