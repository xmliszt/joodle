//
//  GracePeriodManager.swift
//  Joodle
//
//  Manages the 7-day Pro trial window.
//  Historically the trial auto-started for every new user at first launch
//  (the "grace period"). Under the claim funnel (TrialOfferManager) the trial
//  starts only when the user claims it; legacy installs whose auto-started
//  window predates the funnel keep working off the original start date.
//

import Foundation
import UIKit
import Combine
@preconcurrency import UserNotifications

@MainActor
final class TrialReminderDelivery {
    private let queue = DispatchQueue(label: "Joodle.TrialReminder", qos: .utility)
    private var pending: UUID?
    private let remove: @Sendable () -> Void

    init(remove: @escaping @Sendable () -> Void) {
        self.remove = remove
    }

    func begin(start: Date, now: Date = Date()) -> (id: UUID, fireDate: Date)? {
        let fireDate = start.addingTimeInterval(GracePeriodManager.gracePeriodDuration - GracePeriodManager.trialReminderLeadTime)
        guard fireDate > now else {
            cancel()
            return nil
        }
        let id = UUID()
        pending = id
        return (id, fireDate)
    }

    func schedule(_ request: UNNotificationRequest, id: UUID) {
        queue.async {
            UNUserNotificationCenter.current().getNotificationSettings { settings in
                guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
                    return
                }
                Task { @MainActor in
                    self.submitIfCurrent(id) {
                        UNUserNotificationCenter.current().add(request) { error in
                            if let error { NSLog("Failed to schedule trial reminder: %@", error.localizedDescription) }
                            Task { @MainActor in
                                self.didSubmit()
                            }
                        }
                    }
                }
            }
        }
    }

    @discardableResult
    func submitIfCurrent(_ id: UUID, add: @escaping @Sendable () -> Void) -> Bool {
        guard pending == id else { return false }
        queue.async(execute: add)
        return true
    }

    func didSubmit() {
        if pending == nil { queue.async(execute: remove) }
    }

    func cancel() {
        pending = nil
        queue.async(execute: remove)
    }
}

struct StickerTrial {
    static let firstSessionKey = "sticker_pack_first_session"
    static let upgradeKey = "sticker_pack_prior_install"
    static let localBackupKey = "sticker_pack_local_backup"
    static let eligibleKey = "sticker_pack_trial_eligible"
    static let invitedKey = "sticker_pack_trial_invited"
    static let startKey = "sticker_pack_trial_start"
    static let expiredKey = "sticker_pack_trial_expired"

    var eligible = false
    var start: Date?
    var expired = false

    static func claim(defaults: UserDefaults, remoteStart: Date?, paid: Bool, priorEnd: Date?, now: Date) -> Bool {
        let trial = read(defaults: defaults, remoteStart: remoteStart, now: now)
        guard trial.eligible, trial.start == nil, !trial.expired, !paid,
              priorEnd.map({ $0 <= now }) ?? true else { return false }
        defaults.set(now, forKey: startKey)
        return true
    }

    static func read(defaults: UserDefaults, remoteStart: Date?, now: Date) -> Self {
        let local = defaults.object(forKey: startKey) as? Date
        let start = [local, remoteStart].compactMap { $0 }.min()
        if let start, start != local { defaults.set(start, forKey: startKey) }
        if let start, now >= start.addingTimeInterval(GracePeriodManager.gracePeriodDuration),
           !defaults.bool(forKey: expiredKey) {
            defaults.set(true, forKey: expiredKey)
        }
        return Self(eligible: defaults.bool(forKey: eligibleKey), start: start,
                    expired: defaults.bool(forKey: expiredKey))
    }
}

struct TrialAccess {
    let now: Date
    private let originalStart: Date?
    let activeStart: Date?
    let pendingStart: Date?
    let latestStart: Date?
    let latestClaim: Date?

    init(original: Date?, legacy: Date?, sticker: StickerTrial, now: Date) {
        self.now = now
        originalStart = original
        let starts = [original, legacy, sticker.expired ? nil : sticker.start].compactMap { $0 }
        activeStart = starts.filter { GracePeriodManager.hasAccess(start: $0, now: now) }.max()
        pendingStart = starts.filter { $0 > now }.min()
        latestClaim = [original, sticker.start].compactMap { $0 }.max()
        latestStart = [latestClaim, legacy].compactMap { $0 }.max()
    }

    var activeEnd: Date? {
        activeStart?.addingTimeInterval(GracePeriodManager.gracePeriodDuration)
    }

    var canClaimOriginal: Bool {
        originalStart == nil && activeStart == nil && pendingStart == nil
    }

    var daysRemaining: Int {
        guard let activeEnd else { return 0 }
        return Int(ceil(activeEnd.timeIntervalSince(now) / 86_400))
    }

    var nextChange: Date? {
        [activeEnd, pendingStart].compactMap { $0 }.min()
    }
}

@MainActor
class GracePeriodManager: ObservableObject {
    static let shared = GracePeriodManager()

    // MARK: - Constants

    /// Grace period duration: 7 days. nonisolated so TrialOfferManager's pure
    /// phase resolution can read it off the main actor.
    nonisolated static let gracePeriodDuration: TimeInterval = 7 * 24 * 60 * 60

    // MARK: - Storage Keys

    private static let startDateKey = "grace_period_start_date"
    /// Start date of a trial the user explicitly claimed (claim funnel).
    /// Separate from `startDateKey` because that key's earliest-wins iCloud
    /// reconciliation would snap a newly claimed trial back to a legacy
    /// install's long-expired auto-start date.
    private static let claimedStartDateKey = "claimed_trial_start_date"

    /// Identifier for the gentle "trial ending soon" local notification.
    private nonisolated static let trialReminderIdentifier = "joodle_trial_reminder"

    /// Fire the trial reminder this long before expiry (2 days → at day 5 of a 7-day trial).
    static let trialReminderLeadTime: TimeInterval = 2 * 24 * 60 * 60

    // MARK: - Published Properties

    @Published private(set) var lastGraceState = false

    var isInGracePeriod: Bool {
        activeTrialEnd != nil
    }

    nonisolated static func hasAccess(start: Date?, now: Date) -> Bool {
        guard let start else { return false }
        return start <= now && now < start.addingTimeInterval(gracePeriodDuration)
    }

    /// Number of days remaining in the grace period
    @Published private(set) var gracePeriodDaysRemaining: Int = 0

    /// Whether the grace period has expired (start date exists but 7+ days elapsed)
    @Published private(set) var hasGracePeriodExpired: Bool = false

    // MARK: - Private Properties

    private let cloudStore = NSUbiquitousKeyValueStore.default
    private var expirationTimer: Timer?
    private let reminders = TrialReminderDelivery {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [GracePeriodManager.trialReminderIdentifier])
    }

    /// Flag to prevent multiple simultaneous starts
    private var hasAttemptedStart = false

    // MARK: - Initialization

    private init() {
        // Sync iCloud KVS → UserDefaults on init
        cloudStore.synchronize()
        reconcileWithCloud()

        // Calculate initial state
        updateState()

        for name in [UIApplication.significantTimeChangeNotification, UIApplication.willEnterForegroundNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(clockChanged), name: name, object: nil)
        }

        // Listen for iCloud KVS external changes (e.g., from another device)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(cloudStoreDidChange),
            name: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
            object: cloudStore
        )
    }

    deinit {
        expirationTimer?.invalidate()
        NotificationCenter.default.removeObserver(self)
    }

    // MARK: - Public Methods

    /// Reconciles stored trial state and reschedules the reminder on launch.
    func onAppLaunch() {
        guard !hasAttemptedStart else { return }
        hasAttemptedStart = true
        updateState()
        WidgetHelper.shared.updateSubscriptionStatus()
        scheduleTrialReminderIfNeeded()
    }

    /// Starts the 7-day trial the user just claimed. Idempotent: a second
    /// claim (e.g. from another device racing KVS) keeps the earliest date.
    func claimTrial(stickerPack: Bool) -> Bool {
        reconcileWithCloud()
        let now = Date()
        let paid = TrialOfferManager.shared.isPaid
        let key = stickerPack ? StickerTrial.startKey : Self.claimedStartDateKey
        if stickerPack {
            guard StickerTrial.claim(defaults: .standard, remoteStart: remoteStickerStart, paid: paid,
                                     priorEnd: gracePeriodExpirationDate, now: now) else {
                updateState()
                return false
            }
        } else {
            guard !paid, TrialOfferManager.shared.phase != .stickerOffer, access.canClaimOriginal else {
                updateState()
                return false
            }
            if TrialOfferManager.recordClaimOrigin(now, defaults: .standard) {
                cloudStore.set(now, forKey: TrialOfferManager.firstClaimKey)
            }
            UserDefaults.standard.set(now, forKey: key)
        }
        cloudStore.set(now, forKey: key)
        cloudStore.synchronize()
        updateState()
        scheduleTrialReminderIfNeeded()
        AnalyticsManager.shared.trackGracePeriodStarted(startDate: now)
        print("🎉 Claimed trial started: \(now) — expires \(now.addingTimeInterval(Self.gracePeriodDuration))")
        return true
    }

    private var access: TrialAccess {
        TrialAccess(original: originalClaimStartDate, legacy: gracePeriodStartDate, sticker: stickerTrial, now: Date())
    }

    var activeTrialEnd: Date? { access.activeEnd }

    var activeClaimStart: Date? {
        let trial = access
        guard let start = trial.activeStart, start == originalClaimStartDate || start == stickerTrial.start else { return nil }
        return start
    }

    /// The date when the trial expires (nil if never started/claimed)
    var gracePeriodExpirationDate: Date? {
        guard let startDate = effectiveTrialStartDate else { return nil }
        return startDate.addingTimeInterval(Self.gracePeriodDuration)
    }

    /// Fraction (0...1) of the trial elapsed, for the timeline progress fill.
    /// 0 when not started; 1 once expired.
    var gracePeriodProgress: Double {
        guard let startDate = effectiveTrialStartDate else { return 0 }
        let elapsed = Date().timeIntervalSince(startDate)
        return min(max(elapsed / Self.gracePeriodDuration, 0), 1)
    }

    /// 1-based day of the trial (Day 1 starts at the trial start date), or nil
    /// if the trial never started. Keeps counting past the trial's end.
    var currentTrialDay: Int? {
        guard let startDate = effectiveTrialStartDate else { return nil }
        let elapsed = Date().timeIntervalSince(startDate)
        guard elapsed >= 0 else { return 1 }
        return Int(elapsed / (24 * 60 * 60)) + 1
    }

    // MARK: - Private Helpers

    /// Read the legacy (auto-started) grace period start date from
    /// UserDefaults (cache) or iCloud KVS (primary)
    var gracePeriodStartDate: Date? {
        // Check local cache first (faster)
        if let localDate = UserDefaults.standard.object(forKey: Self.startDateKey) as? Date {
            return localDate
        }
        // Fall back to iCloud KVS
        if let cloudDate = cloudStore.object(forKey: Self.startDateKey) as? Date {
            // Restore to local cache
            UserDefaults.standard.set(cloudDate, forKey: Self.startDateKey)
            return cloudDate
        }
        return nil
    }

    private var remoteStickerStart: Date? {
        cloudStore.object(forKey: StickerTrial.startKey) as? Date
    }

    var stickerTrial: StickerTrial {
        StickerTrial.read(defaults: .standard, remoteStart: remoteStickerStart, now: Date())
    }

    var claimedTrialStartDate: Date? {
        access.latestClaim
    }

    var originalClaimStartDate: Date? {
        if let localDate = UserDefaults.standard.object(forKey: Self.claimedStartDateKey) as? Date {
            return localDate
        }
        if let cloudDate = cloudStore.object(forKey: Self.claimedStartDateKey) as? Date {
            UserDefaults.standard.set(cloudDate, forKey: Self.claimedStartDateKey)
            return cloudDate
        }
        return nil
    }

    private var effectiveTrialStartDate: Date? {
        let trial = access
        return trial.activeStart ?? trial.latestStart
    }

    /// Write the start date to both stores
    private func setStartDate(_ date: Date) {
        UserDefaults.standard.set(date, forKey: Self.startDateKey)
        cloudStore.set(date, forKey: Self.startDateKey)
        cloudStore.synchronize()
    }

    /// Reconcile trial state between UserDefaults and iCloud KVS, keeping the
    /// earliest start date seen anywhere (per key). On the first launch after
    /// a reinstall, both stores look empty and a fresh date gets written
    /// before the old one syncs down from iCloud — taking the minimum lets
    /// the late-arriving original win, so reinstalling never restarts a trial.
    private func reconcileWithCloud() {
        TrialOfferManager.reconcileStickerTrial(defaults: .standard, remote: cloudStore.dictionaryRepresentation)
        reconcileEarliestDate(forKey: StickerTrial.startKey)
        reconcileEarliestDate(forKey: Self.startDateKey)
        reconcileEarliestDate(forKey: Self.claimedStartDateKey,
                              origin: cloudStore.object(forKey: TrialOfferManager.firstClaimKey) as? Date)
    }

    private func reconcileEarliestDate(forKey key: String, origin: Date? = nil) {
        let localDate = UserDefaults.standard.object(forKey: key) as? Date
        let cloudDate = cloudStore.object(forKey: key) as? Date

        if let earliest = [localDate, cloudDate, origin].compactMap({ $0 }).min() {
            if localDate != earliest {
                UserDefaults.standard.set(earliest, forKey: key)
                print("☁️ Trial date \(key) snapped back to earliest known date: \(earliest)")
            }
            if cloudDate != earliest {
                cloudStore.set(earliest, forKey: key)
                cloudStore.synchronize()
            }
        }
    }

    /// Recalculate the published state from the stored start date
    private func updateState() {
        let trial = access
        let wasActive = lastGraceState
        lastGraceState = trial.activeStart != nil
        hasGracePeriodExpired = !lastGraceState && trial.pendingStart == nil && trial.latestStart != nil
        gracePeriodDaysRemaining = trial.daysRemaining
        setupExpirationCheck(trial)

        if lastGraceState {
            RemoteAlertService.shared.deferPurchaseAlertDuringTrial(claim: activeClaimStart)
        } else if wasActive {
            cancelTrialReminder()
            if trial.latestStart.map({ $0 <= trial.now }) == true {
                AnalyticsManager.shared.trackGracePeriodExpired()
            }
            if !SubscriptionManager.shared.isSubscribed {
                SubscriptionManager.shared.resetPremiumFeaturesToDefaults()
            }
            TrialOfferManager.shared.refresh()
        }
    }

    // MARK: - Expiration Monitoring

    private func setupExpirationCheck(_ trial: TrialAccess) {
        expirationTimer?.invalidate()
        guard let next = trial.nextChange else { return }
        let interval = max(0.01, min(60, next.timeIntervalSinceNow))
        expirationTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.updateState()
                if self.activeTrialEnd != trial.activeEnd {
                    WidgetHelper.shared.updateSubscriptionStatus()
                    self.scheduleTrialReminderIfNeeded()
                    TrialOfferManager.shared.refresh()
                }
            }
        }
    }

    @objc private func clockChanged() {
        updateState()
        WidgetHelper.shared.updateSubscriptionStatus()
        scheduleTrialReminderIfNeeded()
    }

    @objc private func cloudStoreDidChange(_ notification: Notification) {
        // KVS change notifications are delivered on a background thread; hop to
        // the main actor before touching the @Published state.
        Task { @MainActor in
            reconcileWithCloud()
            updateState()
            TrialOfferManager.shared.refresh()
            WidgetHelper.shared.updateSubscriptionStatus()
            // The start date may have snapped back — move the reminder with it.
            scheduleTrialReminderIfNeeded()
        }
    }

    // MARK: - Trial Reminder

    /// Schedule a gentle local notification ~2 days before the trial ends (day 5 of 7).
    /// Idempotent: re-adding with the same identifier replaces any existing one.
    func scheduleTrialReminderIfNeeded() {
        // Subscribers don't need a trial reminder.
        guard !SubscriptionManager.shared.isSubscribed, let startDate = access.activeStart else {
            cancelTrialReminder()
            return
        }
        guard let reminder = reminders.begin(start: startDate) else { return }

        let components = Calendar.current.dateComponents(
            [.year, .month, .day, .hour, .minute, .second], from: reminder.fireDate
        )
        let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
        let request = UNNotificationRequest(
            identifier: Self.trialReminderIdentifier,
            content: trialReminderContent(),
            trigger: trigger
        )

        reminders.schedule(request, id: reminder.id)
    }

    func cancelTrialReminder() {
        reminders.cancel()
    }

    /// Warm, pressure-free copy for the trial reminder. Joodle's trial has no auto-charge,
    /// so the tone reassures rather than warns — the user simply returns to Free, data intact.
    private func trialReminderContent() -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        content.title = String(localized: "2 more days of Joodle Pro ✨")
        content.body = String(localized: "Hope you're loving Pro! You've got 2 more days of unlimited entries, every widget, and watermark-free sharing. When it ends, nothing's charged — you'll just move to Free.")
        content.sound = .default
        content.userInfo = ["isTrialReminder": true]
        return content
    }

    // MARK: - Testing Methods (Non-Production)

    /// Reset grace period for testing (clears both stores).
    /// Available in all builds so TestFlight/sandbox can run reviewer flows.
    func resetGracePeriod() {
        guard AppEnvironment.isActuallyNonProduction else {
            return
        }

        UserDefaults.standard.removeObject(forKey: StickerTrial.startKey)
        UserDefaults.standard.removeObject(forKey: StickerTrial.expiredKey)
        cloudStore.removeObject(forKey: StickerTrial.startKey)
        UserDefaults.standard.removeObject(forKey: Self.startDateKey)
        UserDefaults.standard.removeObject(forKey: Self.claimedStartDateKey)
        cloudStore.removeObject(forKey: Self.startDateKey)
        cloudStore.removeObject(forKey: Self.claimedStartDateKey)
        UserDefaults.standard.removeObject(forKey: TrialOfferManager.firstClaimKey)
        cloudStore.removeObject(forKey: TrialOfferManager.firstClaimKey)
        cloudStore.synchronize()
        hasAttemptedStart = false
        cancelTrialReminder()
        updateState()
        print("🔄 Grace period reset")
    }

    /// Fire the trial reminder notification shortly (for testing its copy/appearance).
    /// Background the app within a few seconds to see it on the lock screen.
    func sendTrialReminderNow() {
        guard AppEnvironment.isActuallyNonProduction else { return }

        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 5, repeats: false)
        let request = UNNotificationRequest(
            identifier: Self.trialReminderIdentifier + "_debug",
            content: trialReminderContent(),
            trigger: trigger
        )
        UNUserNotificationCenter.current().add(request) { error in
            if let error = error {
                print("❌ [GracePeriod] Error sending test trial reminder: \(error)")
            } else {
                print("✅ [GracePeriod] Test trial reminder will fire in 5s")
            }
        }
    }

    /// Set a custom start date for testing.
    /// Available in all builds so TestFlight/sandbox can run reviewer flows.
    func setGracePeriodStart(_ date: Date) {
        guard AppEnvironment.isActuallyNonProduction else {
            return
        }

        setStartDate(date)
        hasAttemptedStart = true
        updateState()
    }

    /// Set a custom claimed-trial start date for testing (Developer console).
    /// Available in all builds so TestFlight/sandbox can run reviewer flows.
    func setClaimedTrialStart(_ date: Date) {
        guard AppEnvironment.isActuallyNonProduction else {
            return
        }

        UserDefaults.standard.set(date, forKey: Self.claimedStartDateKey)
        cloudStore.set(date, forKey: Self.claimedStartDateKey)
        cloudStore.synchronize()
        hasAttemptedStart = true
        updateState()
        WidgetHelper.shared.updateSubscriptionStatus()
        scheduleTrialReminderIfNeeded()
    }
}
