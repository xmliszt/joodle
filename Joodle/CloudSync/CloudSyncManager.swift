//
//  CloudSyncManager.swift
//  Joodle
//
//  Created by AI Assistant
//

import CloudKit
import Combine
import CoreData
import Foundation
import Network
import Observation
import SwiftData
import SwiftUI
import UIKit

// MARK: - iCloud Sync State Persistence
/// Helper to persist sync state to iCloud KVS so it survives app deletion/reinstall
/// Uses consistent keys across the app:
/// - "is_cloud_sync_enabled_backup" (primary key)
/// - "cloud_sync_was_enabled" (secondary key for redundancy)
enum CloudSyncStatePersistence {
  private static let cloudStore = NSUbiquitousKeyValueStore.default
  // Use the same keys as JoodleApp and PreferencesSyncManager for consistency
  private static let primaryKey = "is_cloud_sync_enabled_backup"
  private static let secondaryKey = "cloud_sync_was_enabled"
  private static let lastSyncTimestampKey = "cloud_sync_enabled_timestamp"

  /// Check if there's any indication of previous sync activity
  static func hasPreviousSyncHistory() -> Bool {
    cloudStore.synchronize()
    // Check if we have a timestamp from previous sync
    return cloudStore.object(forKey: lastSyncTimestampKey) != nil
  }

  /// Get the timestamp of last sync activity
  static func getLastSyncTimestamp() -> Date? {
    cloudStore.synchronize()
    let timestamp = cloudStore.double(forKey: lastSyncTimestampKey)
    guard timestamp > 0 else { return nil }
    return Date(timeIntervalSince1970: timestamp)
  }

  /// Save sync enabled state to iCloud KVS (writes to both keys for redundancy)
  static func saveSyncEnabled(_ enabled: Bool) {
    cloudStore.set(enabled, forKey: primaryKey)
    cloudStore.set(enabled, forKey: secondaryKey)
    if enabled {
      cloudStore.set(Date().timeIntervalSince1970, forKey: lastSyncTimestampKey)
    }
    cloudStore.synchronize()
  }
}

struct CloudSyncActivity {
  private let defaults: UserDefaults
  private let key = "firstFailedCloudImport"
  private var firstFailedImport: Date?
  private var exportFailed = false
  var inFlightCloudKitEvents: [UUID: NSPersistentCloudKitContainer.EventType] = [:]
  var waitingForSync = false

  init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    firstFailedImport = defaults.object(forKey: key) as? Date
  }

  var isSyncing: Bool { waitingForSync || !inFlightCloudKitEvents.isEmpty }
  var isImporting: Bool { inFlightCloudKitEvents.values.contains(.import) }
  var hasFailed: Bool { firstFailedImport != nil || exportFailed }

  static func wasSuccessful(_ succeeded: Bool, error: Error?) -> Bool {
    succeeded && error == nil
  }

  mutating func finish(_ id: UUID, type: NSPersistentCloudKitContainer.EventType, at date: Date, succeeded: Bool) {
    inFlightCloudKitEvents[id] = nil
    waitingForSync = false
    if type == .import {
      firstFailedImport = succeeded ? nil : (firstFailedImport ?? date)
      defaults.set(firstFailedImport, forKey: key)
    } else if type == .export {
      exportFailed = !succeeded
    }
  }

  func canBackUp(now: Date = .now) -> Bool {
    guard !isImporting else { return false }
    guard let firstFailedImport else { return true }
    return now.timeIntervalSince(firstFailedImport) >= BackupScheduler.intervalSeconds
  }
}

@MainActor
@Observable
final class CloudSyncManager {
  // MARK: - Singleton
  static let shared = CloudSyncManager()

  // MARK: - Published State
  var hasError = false
  var errorMessage: String?
  var isCloudAvailable = false

  // System-level iCloud Documents & Data status
  var isSystemCloudEnabled = false

  // Observed sync events (best-effort detection, not guaranteed)
  var lastObservedImport: Date?
  var lastObservedExport: Date?
  private var activity = CloudSyncActivity()
  var isSyncing: Bool { activity.isSyncing }
  var isImporting: Bool { activity.isImporting }
  var canBackUp: Bool { activity.canBackUp() }
  var syncProgress: String = ""
  var isInitialSync = false  // True when syncing for the first time after reinstall
  var initialSyncImportCompleted = false  // True after first import completes during initial sync

  // A missing start notification must not leave the app waiting after sync is enabled.
  private var syncTimeoutTask: Task<Void, Never>?
  private let syncTimeoutSeconds: Double = 30.0

  // MARK: - Private Properties
  private let userPreferences = UserPreferences.shared
  private let networkMonitor = NetworkMonitor.shared
  private let preferencesSyncManager = PreferencesSyncManager.shared
  private var syncEventObserver: NSObjectProtocol?
  private var ubiquityIdentityObserver: NSObjectProtocol?
  private var cloudSyncBackgroundTask: UIBackgroundTaskIdentifier = .invalid

  // Track the ubiquity identity token to detect iCloud Documents & Data changes
  private var currentUbiquityToken: (any NSCoding & NSCopying & NSObjectProtocol)?

  // MARK: - Initialization
  private init() {
    checkSystemCloudAvailability()
    checkCloudAvailability()
    setupCloudKitEventObserver()
    setupUbiquityIdentityObserver()
  }

  // MARK: - System Cloud Availability (iCloud Documents & Data)
  /// Check if iCloud Documents & Data is enabled at the system level
  /// This is separate from CloudKit account status
  private func checkSystemCloudAvailability() {
    // Get the current ubiquity identity token
    currentUbiquityToken = FileManager.default.ubiquityIdentityToken

    // If token exists, iCloud Documents & Data is enabled
    let wasEnabled = self.isSystemCloudEnabled
    self.isSystemCloudEnabled = self.currentUbiquityToken != nil

    // If system cloud was disabled, sync our app preference
    if wasEnabled && !self.isSystemCloudEnabled {
      self.handleSystemCloudDisabled()
    }
  }

  /// Monitor changes to iCloud Documents & Data availability
  private func setupUbiquityIdentityObserver() {
    ubiquityIdentityObserver = NotificationCenter.default.addObserver(
      forName: NSNotification.Name.NSUbiquityIdentityDidChange,
      object: nil,
      queue: .main
    ) { [weak self] _ in
      Task { @MainActor in
        self?.handleUbiquityIdentityChange()
      }
    }
  }

  private nonisolated func removeUbiquityIdentityObserver() {
    // Access observer in a thread-safe way
    MainActor.assumeIsolated {
      if let observer = ubiquityIdentityObserver {
        NotificationCenter.default.removeObserver(observer)
        ubiquityIdentityObserver = nil
      }
    }
  }

  /// Handle changes to ubiquity identity (iCloud Documents & Data toggle in Settings)
  private func handleUbiquityIdentityChange() {
    let newToken = FileManager.default.ubiquityIdentityToken
    let oldToken = currentUbiquityToken

    // Update our token
    currentUbiquityToken = newToken

    // Determine if it changed from enabled to disabled or vice versa
    let wasEnabled = oldToken != nil
    let isNowEnabled = newToken != nil

    isSystemCloudEnabled = isNowEnabled

    if wasEnabled && !isNowEnabled {
      // User disabled iCloud Documents & Data in iOS Settings
      handleSystemCloudDisabled()
    } else if !wasEnabled && isNowEnabled {
      // User enabled iCloud Documents & Data in iOS Settings
      handleSystemCloudEnabled()
    }
  }

  /// Called when system-level iCloud Documents & Data is disabled
  private func handleSystemCloudDisabled() {
    // If our app preference still thinks sync is enabled, disable it
    if userPreferences.isCloudSyncEnabled {
      userPreferences.pauseCloudSync()

      // Update UI state - restart will be needed
      hasError = true
      errorMessage = String(localized: "iCloud was disabled in Settings. Please restart the app.")
    }
  }

  /// Called when system-level iCloud Documents & Data is enabled
  private func handleSystemCloudEnabled() {
    // Don't automatically enable app sync - let user choose
    // Just clear any error messages
    if errorMessage == String(localized: "iCloud was disabled in Settings. Please restart the app.") {
      hasError = false
      errorMessage = nil
    }
  }

  // MARK: - Cloud Availability (CloudKit Account Status)
  func checkCloudAvailability() {
    CKContainer.default().accountStatus { [weak self] status, error in
      Task { @MainActor in
        guard let self = self else { return }
        switch status {
        case .available:
          self.isCloudAvailable = true
          // Only clear errors related to account status
          if self.hasError == true && self.errorMessage?.contains("iCloud account") == true {
            self.hasError = false
            self.errorMessage = nil
          }
        case .noAccount:
          self.isCloudAvailable = false
          self.hasError = true
          self.errorMessage = String(localized: "No iCloud account found. Please sign in to iCloud in Settings.")
        case .restricted:
          self.isCloudAvailable = false
          self.hasError = true
          self.errorMessage = String(localized: "iCloud is restricted on this device.")
        case .couldNotDetermine:
          self.isCloudAvailable = false
          self.hasError = true
          self.errorMessage = String(localized: "Unable to determine iCloud status.")
        case .temporarilyUnavailable:
          self.isCloudAvailable = false
          self.hasError = true
          self.errorMessage = String(localized: "iCloud is temporarily unavailable.")
        @unknown default:
          self.isCloudAvailable = false
          self.hasError = true
          self.errorMessage = String(localized: "Unknown iCloud status.")
        }
      }
    }
  }

  // MARK: - CloudKit Event Observation
  private func setupCloudKitEventObserver() {
    // Observe NSPersistentCloudKitContainer events
    // Note: SwiftData uses CoreData/NSPersistentCloudKitContainer under the hood
    // This is best-effort detection - not officially documented for SwiftData
    syncEventObserver = NotificationCenter.default.addObserver(
      forName: NSPersistentCloudKitContainer.eventChangedNotification,
      object: nil,
      queue: .main
    ) { [weak self] notification in
      MainActor.assumeIsolated { self?.handleCloudKitEvent(notification) }
    }
  }

  private nonisolated func removeSyncEventObserver() {
    MainActor.assumeIsolated {
      if let observer = syncEventObserver {
        NotificationCenter.default.removeObserver(observer)
        syncEventObserver = nil
      }
    }
  }

  private func handleCloudKitEvent(_ notification: Notification) {
    // Extract the event from notification
    guard let userInfo = notification.userInfo,
          let event = userInfo[NSPersistentCloudKitContainer.eventNotificationUserInfoKey] as? NSPersistentCloudKitContainer.Event else {
      return
    }

    let store = ModelContainerManager.shared
    let success = CloudSyncActivity.wasSuccessful(event.succeeded, error: event.error)
    store.tracedPhotos.trackImport(
      in: store.container, isImport: event.type == .import, id: event.identifier,
      endDate: event.endDate, succeeded: success
    )

    // Track in-progress events
    guard let endDate = event.endDate else {
      // Keep the app alive briefly while CloudKit/SQLite work is in-flight.
      activity.inFlightCloudKitEvents[event.identifier] = event.type
      beginCloudSyncBackgroundTaskIfNeeded()

      guard userPreferences.isCloudSyncEnabled else { return }
      switch event.type {
      case .import:
        syncProgress = isInitialSync ? String(localized: "Restoring data from iCloud...") : String(localized: "Downloading from iCloud...")
      case .export:
        syncProgress = String(localized: "Uploading to iCloud...")
      case .setup:
        syncProgress = String(localized: "Setting up iCloud sync...")
      @unknown default:
        syncProgress = String(localized: "Syncing...")
      }
      return
    }

    activity.finish(event.identifier, type: event.type, at: endDate, succeeded: success)
    if !isSyncing { endCloudSyncBackgroundTaskIfNeeded() }
    guard success, userPreferences.isCloudSyncEnabled else {
      syncProgress = ""
      return
    }

    defer { if isSyncing { syncProgress = "" } }
    switch event.type {
    case .import:
      // Data came down from CloudKit
      lastObservedImport = endDate
      WidgetHelper.shared.markWidgetDataOutdated()
      WidgetHelper.shared.scheduleWidgetDataUpdate(in: store.container.mainContext, reload: .ifChanged)
      syncProgress = String(localized: "Import complete")

      // Handle initial sync completion
      if isInitialSync {
        initialSyncImportCompleted = true
        syncProgress = String(localized: "Data restored from iCloud")
        isInitialSync = false
      }

    case .export:
      // Data went up to CloudKit
      lastObservedExport = endDate
      syncProgress = String(localized: "Export complete")

    case .setup:
      // Initial CloudKit setup
      syncProgress = String(localized: "Setup complete")

    @unknown default:
      break
    }
  }

  // MARK: - Enable/Disable Sync
  func enableSync() -> Bool {
    // Check system requirements (subscription is no longer needed)
    guard isSystemCloudEnabled else {
      hasError = true
      errorMessage = String(localized: "iCloud is disabled in Settings. Enable it in 'Settings → [Your Name] → iCloud → Saved to iCloud → Joodle'.")
      return false
    }

    guard isCloudAvailable else {
      hasError = true
      errorMessage = String(localized: "iCloud is not available. Please check your settings.")
      return false
    }

    guard networkMonitor.isConnected else {
      hasError = true
      errorMessage = String(localized: "No internet connection. iCloud sync requires an active internet connection.")
      return false
    }

    userPreferences.isCloudSyncEnabled = true

    // Persist sync state to iCloud KVS (survives app reinstall)
    CloudSyncStatePersistence.saveSyncEnabled(true)
    preferencesSyncManager.saveSyncEnabledToCloud()

    // Note: SwiftData sync happens automatically for journal entries
    // User preferences are intentionally NOT synced - they are device-specific

    // Check if container was created with different sync state
    // CloudKit can only have ONE active sync handler per store
    if ModelContainerManager.shared.needsRestartForSyncChange {
      // Container needs restart but preference is saved
      hasError = false
      errorMessage = nil
      return true
    }

    // Indicate we're expecting sync activity
    activity.waitingForSync = true
    resetSyncTimeout()
    syncProgress = String(localized: "Starting sync...")
    return true
  }

  /// Check if user can enable sync (system requirements met)
  var canEnableSync: Bool {
    return isSystemCloudEnabled &&
           isCloudAvailable &&
           networkMonitor.isConnected
  }

  /// Reason why sync cannot be enabled (for UI display)
  var syncBlockedReason: String? {
    if !isSystemCloudEnabled {
      return String(localized: "iCloud disabled in Settings")
    }
    if !isCloudAvailable {
      return String(localized: "No iCloud account")
    }
    if !networkMonitor.isConnected {
      return String(localized: "No internet connection")
    }
    return nil
  }

  func disableSync() {
    userPreferences.turnOffCloudSync()

    // Persist sync state to iCloud KVS (so reinstall knows sync is disabled)
    CloudSyncStatePersistence.saveSyncEnabled(false)
    preferencesSyncManager.clearSyncEnabledFromCloud()

    // The container can still import until the next launch.
    activity.waitingForSync = false
    syncProgress = ""
    isInitialSync = false

    // Note: We don't remove data from iCloud when disabling,
    // just stop syncing. Data remains in cloud if user re-enables.
  }



  private func resetSyncTimeout() {
    syncTimeoutTask?.cancel()
    syncTimeoutTask = Task {
      do { try await Task.sleep(for: .seconds(syncTimeoutSeconds)) } catch { return }
      activity.waitingForSync = false
    }
  }

  private func beginCloudSyncBackgroundTaskIfNeeded() {
    guard cloudSyncBackgroundTask == .invalid else { return }

    cloudSyncBackgroundTask = UIApplication.shared.beginBackgroundTask(withName: "CloudKitSync") { [weak self] in
      Task { @MainActor in
        self?.endCloudSyncBackgroundTaskIfNeeded()
      }
    }
  }

  private func endCloudSyncBackgroundTaskIfNeeded() {
    guard cloudSyncBackgroundTask != .invalid else { return }

    UIApplication.shared.endBackgroundTask(cloudSyncBackgroundTask)
    cloudSyncBackgroundTask = .invalid
  }

  // MARK: - Reset
  func reset() {
    hasError = false
    errorMessage = nil
  }

  // MARK: - Computed Properties

  /// App-level preference (controlled by the app)
  var appCloudEnabled: Bool {
    return userPreferences.isCloudSyncEnabled
  }

  /// System-level iCloud Documents & Data status (controlled by iOS Settings)
  var systemCloudEnabled: Bool {
    return isSystemCloudEnabled
  }

  /// Whether the toggles are out of sync (app wants cloud but system has it disabled)
  var needsSystemSettingsChange: Bool {
    return appCloudEnabled && !systemCloudEnabled
  }

  var canSync: Bool {
    return isSystemCloudEnabled &&
           isCloudAvailable &&
           networkMonitor.isConnected &&
           userPreferences.isCloudSyncEnabled && !activity.hasFailed
  }

  var statusMessage: String {
    if !isSystemCloudEnabled {
      return String(localized: "iCloud Documents disabled in Settings")
    } else if !isCloudAvailable {
      return String(localized: "iCloud not available")
    } else if !networkMonitor.isConnected {
      return String(localized: "No internet connection")
    } else if userPreferences.isCloudSyncEnabled {
      return String(localized: "Sync enabled")
    } else {
      return String(localized: "Sync disabled")
    }
  }

  /// Detailed sync status message for UI display
  var syncStatusMessage: String {
    if needsSystemSettingsChange {
      return String(localized: "iCloud is disabled in iOS Settings. Enable it in \"Settings → [Your Name] → iCloud → Saved to iCloud -> Joodle\" to sync.")
    } else if systemCloudEnabled && !appCloudEnabled {
      return String(localized: "Sync is disabled in app. Enable it to sync with iCloud.")
    } else if systemCloudEnabled && appCloudEnabled && isCloudAvailable && networkMonitor.isConnected {
      return String(localized: "Sync to iCloud is enabled")
    } else if !isCloudAvailable {
      return String(localized: "No iCloud available. Sign in to iCloud in Settings.")
    } else if !networkMonitor.isConnected {
      return String(localized: "No internet connection")
    } else {
      return String(localized: "Sync disabled")
    }
  }

  // Most recent observed sync event (import or export)
  var lastObservedSync: Date? {
    guard let importDate = lastObservedImport,
          let exportDate = lastObservedExport else {
      return lastObservedImport ?? lastObservedExport
    }
    return max(importDate, exportDate)
  }

  var syncActivityDescription: String {
    if isSyncing {
      return syncProgress.isEmpty ? String(localized: "Syncing...") : syncProgress
    } else if let lastSync = lastObservedSync {
      let formatter = RelativeDateTimeFormatter()
      formatter.unitsStyle = .abbreviated
      let relativeTime = formatter.localizedString(for: lastSync, relativeTo: Date())
      return String(localized: "Last observed: \(relativeTime)")
    } else {
      return String(localized: "No sync observed yet")
    }
  }

  // MARK: - System Settings

  /// Opens iOS Settings app
  func openSystemSettings() {
    if let url = URL(string: "App-prefs:") {
      Task { @MainActor in
        await UIApplication.shared.open(url)
      }
    }
  }

  // MARK: - Cleanup

  func cleanup() {
    activity.inFlightCloudKitEvents.removeAll()
    endCloudSyncBackgroundTaskIfNeeded()

    if let observer = syncEventObserver {
      NotificationCenter.default.removeObserver(observer)
      syncEventObserver = nil
    }
    if let observer = ubiquityIdentityObserver {
      NotificationCenter.default.removeObserver(observer)
      ubiquityIdentityObserver = nil
    }
  }
}

// MARK: - Environment Extension
extension EnvironmentValues {
  @Entry var cloudSyncManager: CloudSyncManager = MainActor.assumeIsolated { CloudSyncManager.shared }
}
