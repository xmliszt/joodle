//
//  WidgetHelper.swift
//  Joodle
//
//  Created by Widget Helper
//

import Foundation
import SwiftUI
import WidgetKit
import SwiftData
import os

// NOTE: WidgetSubscriptionStatus is defined in Shared/WidgetSubscriptionStatus.swift
// and compiled into both the main app and widget extension targets.

// Note: WidgetEntryData is defined in Widgets/WidgetDataManager.swift
// This file uses the same model via App Group shared storage

/// Helper class for updating widget data from the main app
///
/// This class is responsible for syncing data between the main app and the widget.
/// It stores simplified entry data and each day's mood in shared UserDefaults, the drawings and the pictures with
/// photos as files, and triggers targeted widget reloads.
///
/// Usage: Call `updateWidgetData(in:)` whenever entries or moods change in the main app.
/// Use `scheduleWidgetDataUpdate(in:)` for debounced updates during rapid edits (e.g., drawing strokes).
/// Pass `reload: false` to the other updates when batching multiple data writes before a single reload.
final class WidgetHelper: Sendable {
  static let shared = WidgetHelper()

  private static let appGroupIdentifier = "group.dev.liyuxuan.joodle"
  private static let entriesKey = "widgetEntries"
  private let subscriptionKey = "widgetSubscriptionStatus"
  private let themeColorKey = "widgetThemeColor"
  private let startOfWeekKey = "widgetStartOfWeek"
  private let appLanguageKey = "widgetAppLanguage"

  @MainActor private var pendingReload: Reload?

  private let writeQueue = DispatchQueue(label: "dev.liyuxuan.joodle.widget-data", qos: .utility)
  /// Counts the updates, so a running one knows when to stop for a newer one.
  private let latestUpdate = OSAllocatedUnfairLock(initialState: 0)

  /// How many pictures an update draws before it writes a new note or doodle. An edit needs one or two.
  static let picturesBeforeDrawings = 12

  /// Where the widgets read their data.
  struct Storage {
    let defaults: UserDefaults
    let group: URL
  }

  private let storage: @Sendable () -> Storage?
  private let backgroundTime: DoodlePhoto.BackgroundTime
  private let reloadTimelines: @Sendable (_ kinds: [String]) -> Void

  struct EntrySnapshot: Encodable, Sendable {
    let dateString: String
    let hasText: Bool
    let hasDrawing: Bool
    let drawingCount: Int
    let thumbnail: Data?
    let body: String?
    let drawings: [Data]

    enum CodingKeys: CodingKey {
      case dateString, hasText, hasDrawing, drawingCount, thumbnail, body
    }

    init(_ entry: DayEntry) {
      dateString = entry.dateString
      drawings = entry.doodles.map(\.drawingData)
      drawingCount = drawings.count
      hasDrawing = !drawings.isEmpty
      hasText = !entry.body.isEmpty
      body = hasText ? entry.body : nil
      thumbnail = entry.drawingThumbnail20
    }
  }

  /// Make `directory` hold exactly the entries' doodles.
  /// - Returns: Whether a file changed.
  @discardableResult
  static func syncDrawingFiles(
    _ entries: [EntrySnapshot], in directory: URL, while hasTime: () -> Bool = { true }
  ) throws -> Bool {
    var changed = false
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    var obsolete = Set(try FileManager.default.contentsOfDirectory(atPath: directory.path)
      .filter { $0.hasSuffix(".dat") })

    func write(_ data: Data, named name: String) throws {
      guard hasTime() else { throw CancellationError() }
      obsolete.remove(name)
      let url = directory.appendingPathComponent(name)
      guard (try? Data(contentsOf: url)) != data else { return }
      try data.write(to: url, options: .atomic)
      changed = true
    }

    for entry in entries {
      for (index, data) in entry.drawings.enumerated() {
        try write(data, named: "\(entry.dateString)-\(index).dat")
        if index == 0 {
          try write(data, named: "\(entry.dateString).dat")
        }
      }
    }
    for name in obsolete {
      guard hasTime() else { throw CancellationError() }
      try FileManager.default.removeItem(at: directory.appendingPathComponent(name))
      changed = true
    }
    return changed
  }

  // MARK: - Widget Kind Constants

  /// All widget kind strings — used for full reloads
  private static let allWidgetKinds = [
    "TodayDoodleWidget",
    "WeekGridWidget",
    "MonthGridWidget",
    "RandomJoodleWidget",
    "AnniversaryWidget",
    "YearGridWidget",
    "YearGridJoodleWidget",
    "YearGridJoodleNoEmptyDotsWidget",
    "TodayMoodWidget",
    "WeekMoodWidget",
    "MonthMoodWidget",
    "YearMoodWidget",
    "WeekColoredDoodlesWidget",
    "MonthColoredDoodlesWidget",
    "YearColoredDoodlesWidget",
  ]

  /// Only widgets that depend on start-of-week preference
  private static let startOfWeekWidgetKinds = [
    "WeekGridWidget",
    "MonthGridWidget",
    "WeekMoodWidget",
    "MonthMoodWidget",
    "WeekColoredDoodlesWidget",
    "MonthColoredDoodlesWidget",
  ]

  // MARK: - Debounce State

  /// In-flight debounce task for `scheduleWidgetDataUpdate`.
  /// Cancelled and replaced on every new call so only the last update fires.
  @MainActor private var debounceTask: Task<Void, Never>?

  init(
    storage: @escaping @Sendable () -> Storage? = WidgetHelper.sharedStorage,
    backgroundTime: @escaping DoodlePhoto.BackgroundTime = {
      DoodlePhoto.backgroundTime(named: "UpdateWidgets", expired: $0)
    },
    reloadTimelines: @escaping @Sendable (_ kinds: [String]) -> Void = {
      $0.forEach(WidgetCenter.shared.reloadTimelines(ofKind:))
    }
  ) {
    self.storage = storage
    self.backgroundTime = backgroundTime
    self.reloadTimelines = reloadTimelines
  }

  @Sendable private static func sharedStorage() -> Storage? {
    guard let defaults = UserDefaults(suiteName: appGroupIdentifier),
      let group = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier)
    else { return nil }
    return Storage(defaults: defaults, group: group)
  }

  // MARK: - Targeted Reload Helpers

  /// Reload only the specified widget kinds via `WidgetCenter.reloadTimelines(ofKind:)`.
  /// This conserves iOS refresh budget by skipping widgets whose data hasn't changed.
  func reloadWidgets(ofKinds kinds: [String]) {
    reloadTimelines(kinds)
  }

  /// Convenience: reload all widgets.
  func reloadAllWidgets() {
    reloadWidgets(ofKinds: Self.allWidgetKinds)
  }

  // MARK: - Subscription Status

  /// Update subscription status for widget extension
  /// - Parameter reload: When `true` (default), immediately reloads all widget timelines.
  ///   Pass `false` when batching multiple data writes before a single manual reload.
  @MainActor func updateSubscriptionStatus(reload: Bool = true) {
    guard let sharedDefaults = UserDefaults(suiteName: Self.appGroupIdentifier) else {
      print("Failed to access shared UserDefaults for widget subscription")
      return
    }

    let subscription = SubscriptionManager.shared
    let grace = GracePeriodManager.shared
    let status = Self.subscriptionStatus(
      paid: subscription.isSubscribed, lifetime: subscription.isLifetimeUser,
      paidEnd: subscription.subscriptionPeriod.accessEnd,
      trialEnd: grace.activeTrialEnd
    )

    guard Self.accessChanged(from: Self.loadSubscriptionStatus(from: sharedDefaults), to: status) else { return }

    do {
      let data = try JSONEncoder().encode(status)
      sharedDefaults.set(data, forKey: subscriptionKey)
      sharedDefaults.synchronize()

      if reload {
        // Subscription affects all widgets (access control overlay)
        reloadAllWidgets()
      }
    } catch {
      print("Failed to encode subscription status: \(error)")
    }
  }

  static func accessChanged(from previous: WidgetSubscriptionStatus?, to current: WidgetSubscriptionStatus) -> Bool {
    previous?.hasPremiumAccess != current.hasPremiumAccess || previous?.expirationDate != current.expirationDate
  }

  static func subscriptionStatus(paid: Bool, lifetime: Bool, paidEnd: Date?, trialEnd: Date?, now: Date = Date()) -> WidgetSubscriptionStatus {
    let end = [paid ? paidEnd : nil, trialEnd].compactMap { $0 }.filter { $0 > now }.max()
    return WidgetSubscriptionStatus(
      hasPremiumAccess: lifetime || end != nil,
      expirationDate: lifetime ? .distantFuture : end
    )
  }

  /// Load subscription status (for widget extension use)
  static func loadSubscriptionStatus(from sharedDefaults: UserDefaults) -> WidgetSubscriptionStatus? {
    guard let data = sharedDefaults.data(forKey: "widgetSubscriptionStatus") else {
      return nil
    }

    do {
      return try JSONDecoder().decode(WidgetSubscriptionStatus.self, from: data)
    } catch {
      print("Failed to decode subscription status: \(error)")
      return nil
    }
  }

  // MARK: - Theme Color

  /// Update theme color for widget extension
  /// - Parameter reload: When `true` (default), immediately reloads all widget timelines.
  ///   Pass `false` when batching multiple data writes before a single manual reload.
  @MainActor func updateThemeColor(reload: Bool = true) {
    guard let sharedDefaults = UserDefaults(suiteName: Self.appGroupIdentifier) else {
      print("Failed to access shared UserDefaults for widget theme color")
      return
    }

    let colorName = UserPreferences.shared.accentColor.rawValue
    sharedDefaults.set(colorName, forKey: themeColorKey)
    sharedDefaults.synchronize()

    if reload {
      // Theme color affects all widgets
      reloadAllWidgets()
    }
  }

  /// Load theme color for widget extension use
  /// - Parameter sharedDefaults: The shared UserDefaults from App Group
  /// - Returns: The Color to use for accent, defaults to asset catalog accent if not set
  static func loadThemeColor(from sharedDefaults: UserDefaults) -> Color {
    guard let colorName = sharedDefaults.string(forKey: "widgetThemeColor"),
          let themeColor = ThemeColor(rawValue: colorName) else {
      // Fallback to default theme color
      return ThemeColor.defaultColor.color
    }
    return themeColor.color
  }

  // MARK: - Start of Week

  /// Update start-of-week preference for widget extension
  /// - Parameter reload: When `true` (default), reloads only the week and month widgets.
  ///   Pass `false` when batching multiple data writes before a single manual reload.
  @MainActor func updateStartOfWeek(reload: Bool = true) {
    guard let sharedDefaults = UserDefaults(suiteName: Self.appGroupIdentifier) else {
      print("Failed to access shared UserDefaults for widget start of week")
      return
    }

    let startOfWeek = UserPreferences.shared.startOfWeek
    sharedDefaults.set(startOfWeek, forKey: startOfWeekKey)
    sharedDefaults.synchronize()

    if reload {
      // Only the week and month widgets depend on start-of-week
      reloadWidgets(ofKinds: Self.startOfWeekWidgetKinds)
    }
  }

  // MARK: - App Language

  /// Update app language preference for widget extension
  /// - Parameter reload: When `true` (default), immediately reloads all widget timelines.
  ///   Pass `false` when batching multiple data writes before a single manual reload.
  @MainActor func updateAppLanguage(reload: Bool = true) {
    guard let sharedDefaults = UserDefaults(suiteName: Self.appGroupIdentifier) else {
      print("Failed to access shared UserDefaults for widget app language")
      return
    }

    let language = UserPreferences.shared.appLanguage
    sharedDefaults.set(language, forKey: appLanguageKey)
    sharedDefaults.synchronize()

    if reload {
      // Language affects all widgets (date formatting, localized strings)
      reloadAllWidgets()
    }
  }

  // MARK: - Widget Data (Entries and Moods)

  /// When to reload the widget timelines after writing the widget data.
  enum Reload { case ifChanged, always }

  /// Write what the widgets show and reload them. Only the unsaved changes of
  /// `modelContext` are handled on the main thread; the rest runs in `writeQueue`.
  @MainActor func updateWidgetData(in modelContext: ModelContext, reload: Reload = .always) {
    debounceTask?.cancel()
    // iOS ends an app that it suspends while the shared store is in use.
    let expired = OSAllocatedUnfairLock(initialState: false)
    guard let end = backgroundTime({ [self] in
      expired.withLock { $0 = true }
      // An expired write may have published the last change without reloading the timelines.
      pendingReload = .always
    }) else { return markWidgetDataOutdated() }

    guard !expired.withLock({ $0 }) else { return end() }
    let reload = pendingReload == .always ? .always : reload
    pendingReload = nil

    // The journal is read in another context, which only sees what is saved.
    if modelContext.hasChanges {
      do {
        try modelContext.save()
      } catch {
        NSLog("Widget update could not save the latest changes: %@", error.localizedDescription)
        markWidgetDataOutdated()
      }
    }

    let update = latestUpdate.withLock { $0 += 1; return $0 }
    writeQueue.async { [self, container = modelContext.container] in
      defer { end() }
      guard let storage = storage() else {
        Task { @MainActor in pendingReload = .always }
        return
      }
      writeWidgetData(
        from: container, to: storage, reload: reload, hasTime: { !expired.withLock { $0 } },
        isLatest: { latestUpdate.withLock { $0 } == update })
    }
  }

  func writeWidgetData(
    from container: ModelContainer, to storage: Storage, reload: Reload, hasTime: () -> Bool, isLatest: () -> Bool
  ) {
    do {
      let journal = try autoreleasepool {
        try Self.readJournal(in: container, picturesIn: WidgetPicture.directory(in: storage.group), while: hasTime)
      }
      let changed = Self.saveWidgetData(
        entries: journal.entries, moodsByDate: journal.moodsByDate, to: storage.defaults,
        drawingsIn: storage.group.appendingPathComponent("drawings", isDirectory: true),
        pictures: journal.pictures, while: hasTime)
      guard hasTime() else { return }
      if reload == .always || changed { reloadAllWidgets() }
      // Many pictures are missing after a restore. A newer update must not wait for them.
      let rest = journal.pictures.write(journal.entries, today: CalendarDate.today().dateString) {
        hasTime() && isLatest()
      }
      if rest.changed && hasTime() { reloadAllWidgets() }
    } catch is CancellationError {
      return
    } catch {
      NSLog("Failed to read the journal for the widgets: %@", error.localizedDescription)
      Task { @MainActor in pendingReload = .always }
    }
  }

  /// Read every saved day and mood.
  static func readJournal(
    in container: ModelContainer, picturesIn directory: URL, while hasTime: () -> Bool
  ) throws -> (entries: [EntrySnapshot], moodsByDate: [String: Mood], pictures: WidgetPictureWriter) {
    guard hasTime() else { throw CancellationError() }
    let context = ModelContext(container)
    let entries = DayEntry.entriesByDate(try context.fetch(FetchDescriptor<DayEntry>()))
    let snapshots = try entries.values.map { entry in
      guard hasTime() else { throw CancellationError() }
      return EntrySnapshot(entry)
    }
    guard hasTime() else { throw CancellationError() }
    let moods = DayMood.moodsByDate(try context.fetch(FetchDescriptor<DayMood>()))
    guard hasTime() else { throw CancellationError() }
    return (snapshots, moods, try WidgetPictureWriter(container: container, directory: directory))
  }

  /// Save what the widgets show. The moods are saved even when a drawing file
  /// cannot be written. The new pictures of the latest days come before the drawings,
  /// and old ones go last, so a widget that loads in between finds the picture of its drawing.
  /// - Returns: Whether anything the widgets show changed.
  static func saveWidgetData(
    entries: [EntrySnapshot], moodsByDate: [String: Mood], to defaults: UserDefaults, drawingsIn directory: URL,
    pictures: WidgetPictureWriter, today: String = CalendarDate.today().dateString, while hasTime: () -> Bool
  ) -> Bool {
    guard hasTime() else { return false }
    var changed = WidgetMoodStore.load(from: defaults) != moodsByDate
    WidgetMoodStore.save(moodsByDate, to: defaults)
    do {
      let encoder = JSONEncoder()
      encoder.outputFormatting = .sortedKeys
      let data = try encoder.encode(entries.sorted { $0.dateString < $1.dateString })
      let written = pictures.write(entries, today: today, limit: picturesBeforeDrawings, while: hasTime)
      guard hasTime() else { return false }
      if written.changed { changed = true }
      if try syncDrawingFiles(entries, in: directory, while: hasTime) { changed = true }
      guard hasTime() else { return false }
      if defaults.data(forKey: entriesKey) != data {
        defaults.set(data, forKey: entriesKey)
        changed = true
      }
      if try pictures.removeAll(except: written.names, while: hasTime) { changed = true }
    } catch is CancellationError {
      return false
    } catch {
      NSLog("Widget entry refresh failed: %@", error.localizedDescription)
    }
    defaults.synchronize()
    return changed
  }

  /// Note that iCloud may have changed the store, or that a write was left out.
  @MainActor func markWidgetDataOutdated() {
    pendingReload = pendingReload ?? .ifChanged
  }

  /// Retry an interrupted update or check for changes from iCloud.
  @MainActor func updateOutdatedWidgetData(in container: ModelContainer) {
    guard pendingReload != nil else { return }
    updateWidgetData(in: container.mainContext, reload: .ifChanged)
  }

  // MARK: - Debounced Widget Update

  /// Schedule a debounced widget data update.
  ///
  /// Use this during rapid edits (e.g., each drawing stroke triggers `modelContext.save()`).
  /// The actual `updateWidgetData(in:)` call fires only after `debounceInterval` seconds
  /// of inactivity, preventing excessive `WidgetCenter.reloadTimelines` calls.
  ///
  /// - Parameters:
  ///   - modelContext: The SwiftData model context that holds the latest changes
  ///   - reload: When to reload all widget timelines
  ///   - debounceInterval: Seconds to wait after the last call before firing (default 2s)
  @MainActor func scheduleWidgetDataUpdate(
    in modelContext: ModelContext, reload: Reload = .always, debounceInterval: TimeInterval = 2.0
  ) {
    // Cancel any pending update
    debounceTask?.cancel()

    debounceTask = Task { @MainActor in
      try? await Task.sleep(nanoseconds: UInt64(debounceInterval * 1_000_000_000))
      guard !Task.isCancelled else { return }
      updateWidgetData(in: modelContext, reload: reload)
    }
  }
}
