//
//  TrialOfferManager.swift
//  Joodle
//
//  Owns the claim-based 7-day trial offer funnel:
//
//    dormant → offerAvailable → claimWindow → postTrial(offerExpired)
//                        ↘ trialActive (claimed) → postTrial(trialEnded)
//
import Combine
import Foundation
import UIKit
import StoreKit

// MARK: - Funnel Phase Model

/// Where a user stands in the claim funnel. File-scope (not nested in the
/// @MainActor manager) so pure helpers and unit tests can build and compare
/// values without actor isolation.
enum TrialFunnelPhase: Equatable {
  enum PostTrialReason: String, Equatable {
    /// A claimed (or legacy auto) trial ran its 7 days.
    case trialEnded = "trial_ended"
    /// The claim window lapsed without the trial ever being claimed.
    case offerExpired = "offer_expired"
  }

  case dormant
  /// The claim paywall may be shown; no countdown is running yet.
  case offerAvailable
  case stickerOffer
  case trialPending
  /// The claim paywall was dismissed — the claim countdown is running.
  case claimWindow(end: Date)
  /// A trial (claimed, or a legacy auto-started grace period) is running.
  case trialActive
  /// The trial ended or the claim offer expired — 50%-off territory.
  case postTrial(reason: PostTrialReason)
  /// The user owns a subscription or lifetime purchase; the funnel is done.
  case converted
}

/// One-tap canonical funnel states for the Developer console, so every branch
/// of the conversion funnel can be exercised end-to-end in debug/TestFlight
/// builds without waiting out real clocks. Labels are verbatim developer-UI
/// strings and intentionally bypass localization.
enum FunnelDebugScenario: String, CaseIterable, Identifiable {
  case freshNewInstall
  case atDoodleLimit
  case claimWindowActive
  case claimWindowExpired
  case trialActiveDay2
  case trialEndingSoon
  case trialEnded
  case legacyWinback
  case legacyMidTrial

  var id: String { rawValue }

  var title: String {
    switch self {
    case .freshNewInstall: return "Fresh new install"
    case .atDoodleLimit: return "At doodle limit → claim offer due"
    case .claimWindowActive: return "Claim window running (12h left)"
    case .claimWindowExpired: return "Claim window expired (offer lost)"
    case .trialActiveDay2: return "Claimed trial active — day 2"
    case .trialEndingSoon: return "Claimed trial ends in 2 minutes"
    case .trialEnded: return "Claimed trial ended"
    case .legacyWinback: return "Legacy install — winback offer"
    case .legacyMidTrial: return "Legacy install — auto-trial day 3"
    }
  }

  /// What the tester should do/expect after applying the scenario.
  var hint: String {
    switch self {
    case .freshNewInstall:
      return "Restart onboarding to try the first-calendar invitation. Existing drawings stay intact."
    case .atDoodleLimit:
      return "Free limit set to your current doodle count (min 1). Relaunch to auto-present the claim paywall; the canvas gate and Settings routes offer the claim too."
    case .claimWindowActive:
      return "Claim countdown ends in 12h. Check the Settings banner; tapping it reopens the claim paywall."
    case .claimWindowExpired:
      return "Offer forfeited. Relaunch to see the post-trial sheet (offer-expired copy) and the 50%-off window arm."
    case .trialActiveDay2:
      return "Pro is on via the claimed trial (day 2 of 7). Settings banner shows trial status."
    case .trialEndingSoon:
      return "Trial expires in ~2 minutes — keep the app open to watch Pro switch off live, or relaunch after it lapses for the post-trial sheet."
    case .trialEnded:
      return "Trial is over. Relaunch to see the trial-ended sheet, the 50%-off window, and the review prompt after dismissing the sheet."
    case .legacyWinback:
      return "Legacy cohort (30-doodle limit), auto-trial expired a month ago. Relaunch to auto-present the winback claim paywall."
    case .legacyMidTrial:
      return "Legacy cohort mid auto-trial (day 3). No claim offer while it runs; it becomes a winback when the trial ends."
    }
  }

  var icon: String {
    switch self {
    case .freshNewInstall: return "sparkles"
    case .atDoodleLimit: return "scribble.variable"
    case .claimWindowActive: return "timer"
    case .claimWindowExpired: return "timer.slash"
    case .trialActiveDay2: return "crown"
    case .trialEndingSoon: return "hourglass.tophalf.filled"
    case .trialEnded: return "hourglass.bottomhalf.filled"
    case .legacyWinback: return "gift"
    case .legacyMidTrial: return "clock.arrow.circlepath"
    }
  }
}

/// Raw inputs for phase resolution, separated out so the transition logic is
/// a pure function the unit tests can drive without singletons or clocks.
struct TrialFunnelSnapshot {
  var isSubscribed: Bool
  var isLegacyInstall: Bool
  var legacyStart: Date?
  var claimedTrialStart: Date?
  var claimWindowEnd: Date?
  var doodleCount: Int
  var freeLimit: Int
  var now: Date
  var stickerTrial = StickerTrial()
}

enum TrialInvitation: String, Identifiable {
  case stickerPack = "sticker_pack"
  case calendar = "first_calendar"
  case settings = "settings_early"
  case limit = "doodle_limit"
  case canvas = "entry_limit"
  case banner = "settings_claim_banner"

  var id: String { rawValue }
  var isEarly: Bool { self == .calendar || self == .settings }

  static func automatic(phase: TrialFunnelPhase, activated: Bool, invited: Bool, limitShown: Bool, stickerInvited: Bool = false) -> Self? {
    switch phase {
    case .stickerOffer where !stickerInvited: .stickerPack
    case .dormant where activated && !invited && !limitShown: .calendar
    case .offerAvailable where !limitShown: .limit
    default: nil
    }
  }

  func startsCountdown(in phase: TrialFunnelPhase) -> Bool {
    self != .stickerPack && !isEarly && phase == .offerAvailable
  }
}

struct VerifiedTrialPurchases {
  private var deadlines: [UInt64: Date] = [:]

  mutating func record(_ transaction: some StickerEntitlement, id: UInt64, now: Date) {
    deadlines = deadlines.filter { $0.value > now }
    guard transaction.revocationDate == nil, !transaction.isUpgraded,
          VerifiedStickerPurchase.matches(transaction.productID) else {
      deadlines[id] = nil
      return
    }
    deadlines[id] = JoodleProducts.lifetimeIDs.contains(transaction.productID) ? .distantFuture : transaction.expirationDate
  }

  func blocksTrial(at now: Date) -> Bool {
    deadlines.values.contains { $0 > now }
  }
}

@MainActor
final class TrialOfferManager: ObservableObject {
  static let shared = TrialOfferManager()

  // MARK: - Constants

  static let claimWindowDuration: TimeInterval = 72 * 60 * 60

  // MARK: - Storage Keys

  // nonisolated so the pure/static helpers below (and SubscriptionManager's
  // nonisolated limit resolution) can read them off the main actor.
  private nonisolated static let migrationVersionKey = "conversion_funnel_version"
  private nonisolated static let legacyInstallKey = "funnel_is_legacy_install"
  nonisolated static let freeJoodleLimitKey = "free_joodle_limit"
  nonisolated static let firstSessionKey = "first_session_trial"
  private static let firstDrawingDateKey = "first_calendar_drawing_date"
  private static let paidTraceCompletedKey = "paid_trace_completed"
  private nonisolated static let activatedKey = "first_doodle_on_calendar"
  private nonisolated static let invitedKey = "first_calendar_invited"
  private nonisolated static let traceCompletedKey = "trial_trace_completed"
  private nonisolated static let claimWindowEndKey = "trial_claim_window_end"
  private nonisolated static let offerAutoPresentedKey = "trial_offer_autopresented"
  private nonisolated static let pendingOriginKey = "first_session_pending_origin"
  private nonisolated static let pendingClaimKey = "first_session_pending_claim"
  private nonisolated static let pendingWindowKey = "first_session_pending_window_end"
  nonisolated static let firstClaimKey = "first_session_claim_date"
  private nonisolated static let firstWindowKey = "first_session_window_end"
  private nonisolated static let datedOrigins = [
    (date: "claimed_trial_start_date", origin: firstClaimKey, pending: pendingClaimKey),
    (date: claimWindowEndKey, origin: firstWindowKey, pending: pendingWindowKey)
  ]
  private nonisolated static let firstLimitKey = "first_session_limit_shown"
  private nonisolated static let endedKey = "trial_ended_sheet_shown"
  private nonisolated static let expiredKey = "offer_expired_sheet_shown"
  private nonisolated static let postTrialSheetShownKey = "post_trial_sheet_shown"

  // MARK: - Phase Resolution

  /// Pure phase resolution — the single source of truth for funnel state.
  nonisolated static func resolvePhase(_ s: TrialFunnelSnapshot) -> TrialFunnelPhase {
    if s.isSubscribed { return .converted }

    let access = TrialAccess(original: s.claimedTrialStart, legacy: s.legacyStart, sticker: s.stickerTrial, now: s.now)
    if access.activeStart != nil { return .trialActive }
    if access.pendingStart != nil { return .trialPending }
    if s.stickerTrial.start != nil || s.stickerTrial.expired { return .postTrial(reason: .trialEnded) }
    if s.claimedTrialStart == nil, let end = s.claimWindowEnd, end > s.now { return .claimWindow(end: end) }
    if s.stickerTrial.eligible { return .stickerOffer }
    if s.claimedTrialStart != nil { return .postTrial(reason: .trialEnded) }

    if s.claimWindowEnd != nil { return .postTrial(reason: .offerExpired) }

    // Legacy installs whose auto trial is over get the claim offer as a
    // winback regardless of doodle count; new installs earn it by using up
    // their free allowance.
    if s.isLegacyInstall { return .offerAvailable }
    return s.doodleCount >= s.freeLimit ? .offerAvailable : .dormant
  }

  // MARK: - Published State

  /// Bumped whenever any underlying input changes so SwiftUI re-reads `phase`.
  @Published private(set) var stateVersion = 0

  /// Doodle count last reported by the UI; feeds the new-install offer trigger.
  private var lastKnownDoodleCount = 0

  private var foregroundObserver: AnyCancellable?
  private var windowExpiryTimer: Timer?
  private let cloudStore = NSUbiquitousKeyValueStore.default

  private init() {
    foregroundObserver = NotificationCenter.default
      .publisher(for: UIApplication.willEnterForegroundNotification)
      .sink { [weak self] _ in
        let start = Date()
        Task { @MainActor [weak self] in
          LaunchModalCoordinator.shared.beginVisit(at: start)
          self?.refresh()
        }
      }

    NotificationCenter.default.addObserver(
      self,
      selector: #selector(cloudStoreDidChange),
      name: NSUbiquitousKeyValueStore.didChangeExternallyNotification,
      object: cloudStore
    )

    reconcileWithCloud()
    scheduleWindowExpiryTick()
  }

  deinit {
    windowExpiryTimer?.invalidate()
    foregroundObserver?.cancel()
    NotificationCenter.default.removeObserver(self)
  }

  // MARK: - Migration (runs once, before anything reads the free limit)

  nonisolated static func migrateFunnelStateIfNeeded() {
    let defaults = UserDefaults.standard
    let cloud = NSUbiquitousKeyValueStore.default
    cloud.synchronize()
    let local = defaults.dictionaryRepresentation()
    let remote = cloud.dictionaryRepresentation
    reconcileStickerTrial(defaults: defaults, remote: remote)
    guard defaults.integer(forKey: migrationVersionKey) < 2 else { return }
    let isLegacy = local["grace_period_start_date"] != nil || remote["grace_period_start_date"] != nil
      || defaults.bool(forKey: legacyInstallKey)
      || cloud.longLong(forKey: freeJoodleLimitKey) >= SubscriptionManager.legacyFreeJoodlesAllowed
    let limit = max(defaults.integer(forKey: freeJoodleLimitKey), Int(cloud.longLong(forKey: freeJoodleLimitKey)),
                    isLegacy ? SubscriptionManager.legacyFreeJoodlesAllowed : SubscriptionManager.baseFreeJoodlesAllowed)

    defaults.set(isFirstSessionInstall(local: local, remote: [:]), forKey: firstSessionKey)
    reconcileCohort(defaults: defaults, remote: remote)
    defaults.set(isLegacy, forKey: legacyInstallKey)
    defaults.set(limit, forKey: freeJoodleLimitKey)
    defaults.set(2, forKey: migrationVersionKey)
    if isLegacy {
      cloud.set(Int64(limit), forKey: freeJoodleLimitKey)
      cloud.synchronize()
    }
  }

  private nonisolated static let priorKeys = [
    migrationVersionKey, freeJoodleLimitKey, legacyInstallKey, "grace_period_start_date",
    "claimed_trial_start_date", claimWindowEndKey, offerAutoPresentedKey, postTrialSheetShownKey,
    "subscriptionProductID", "subscriptionExpirationDate"
  ]

  nonisolated static func reconcileStickerTrial(defaults: UserDefaults, remote: [String: Any],
                                                restoredDrawing: Bool = false) {
    let firstCheck = defaults.object(forKey: StickerTrial.eligibleKey) == nil
    let activityKeys = ["claimed_trial_start_date", claimWindowEndKey, offerAutoPresentedKey, postTrialSheetShownKey,
                        firstClaimKey, firstWindowKey, firstLimitKey, activatedKey, invitedKey, endedKey, expiredKey, StickerTrial.invitedKey]
    let priorInstall = firstCheck && (defaults.bool(forKey: "hasCompletedOnboarding")
      || defaults.bool(forKey: "isRevisitFromSettings") || defaults.bool(forKey: legacyInstallKey)
      || defaults.integer(forKey: freeJoodleLimitKey) >= SubscriptionManager.legacyFreeJoodlesAllowed
      || (activityKeys + ["grace_period_start_date", "subscriptionProductID", "subscriptionExpirationDate"])
        .contains { defaults.object(forKey: $0) != nil })
    let confirmed = priorInstall || remote[StickerTrial.eligibleKey] as? Bool == true
      || remote["hasCompletedOnboarding"] as? Bool == true || remote["grace_period_start_date"] != nil
      || remote["subscriptionProductID"] != nil || remote["subscriptionExpirationDate"] != nil
      || remote[legacyInstallKey] as? Bool == true || remote[firstSessionKey] as? Bool == false
      || (remote[freeJoodleLimitKey] as? Int ?? 0) >= SubscriptionManager.legacyFreeJoodlesAllowed
    if confirmed { defaults.set(true, forKey: StickerTrial.upgradeKey) }
    if remote[StickerTrial.invitedKey] as? Bool == true { defaults.set(true, forKey: StickerTrial.invitedKey) }
    let localSession = defaults.object(forKey: StickerTrial.firstSessionKey) as? Date
    let session = [localSession, remote[StickerTrial.firstSessionKey] as? Date].compactMap { $0 }.min()
    if session != localSession { defaults.set(session, forKey: StickerTrial.firstSessionKey) }

    if firstCheck, !defaults.bool(forKey: "hasCompletedOnboarding"), defaults.bool(forKey: firstSessionKey),
       defaults.integer(forKey: migrationVersionKey) >= 2, remote["is_cloud_sync_enabled_backup"] as? Bool == true {
      defaults.set(true, forKey: StickerTrial.localBackupKey)
    }
    let backup = remote["cloud_sync_was_enabled"] as? Bool == true
      || (remote["is_cloud_sync_enabled_backup"] as? Bool == true && !defaults.bool(forKey: StickerTrial.localBackupKey))
    let earlierHistory = session.map { start in
      let sync = (remote["cloud_sync_enabled_timestamp"] as? Double).map { Date(timeIntervalSince1970: $0) }
      return [sync, remote["claimed_trial_start_date"] as? Date, remote[firstClaimKey] as? Date,
              remote[claimWindowEndKey] as? Date].compactMap { $0 }.contains { $0 < start }
    } ?? false
    let history = restoredDrawing || backup || activityKeys.contains { key in
      guard let value = remote[key] else { return false }
      guard !firstCheck, let local = defaults.object(forKey: key) else { return true }
      if let date = value as? Date, let known = local as? Date { return date < known }
      return false
    }
    let eligible = defaults.bool(forKey: StickerTrial.upgradeKey)
      || earlierHistory || (session == nil && (history || defaults.bool(forKey: StickerTrial.eligibleKey)))
    if firstCheck || defaults.bool(forKey: StickerTrial.eligibleKey) != eligible {
      defaults.set(eligible, forKey: StickerTrial.eligibleKey)
    }
  }

  nonisolated static func recordStickerCohort(defaults: UserDefaults, remote: [String: Any], firstDrawing: Bool,
                                             now: Date = Date()) {
    reconcileStickerTrial(defaults: defaults, remote: remote, restoredDrawing: !firstDrawing)
    if firstDrawing, !defaults.bool(forKey: StickerTrial.eligibleKey), defaults.object(forKey: StickerTrial.firstSessionKey) == nil {
      defaults.set(now, forKey: StickerTrial.firstSessionKey)
    }
  }

  nonisolated static func isFirstSessionInstall(local: [String: Any], remote: [String: Any]) -> Bool {
    guard local[firstSessionKey] as? Bool != false, remote[firstSessionKey] as? Bool != false else { return false }
    return local["hasCompletedOnboarding"] as? Bool != true && local["isRevisitFromSettings"] as? Bool != true
      && !priorKeys.contains { local[$0] != nil }
      && !priorKeys.contains { key in
        guard remote[key] != nil else { return false }
        switch key {
        case "claimed_trial_start_date": return !matchesDate(remote, key, firstClaimKey)
        case claimWindowEndKey: return !matchesDate(remote, key, firstWindowKey)
        case offerAutoPresentedKey: return remote[firstLimitKey] as? Bool != true
        default: return true
        }
      }
  }

  private nonisolated static func matchesDate(_ state: [String: Any], _ key: String, _ origin: String) -> Bool {
    guard let date = state[key] as? Date else { return false }
    return date == state[origin] as? Date
  }

  var usesFirstSessionTrial: Bool {
    UserDefaults.standard.bool(forKey: Self.firstSessionKey) && !isLegacyInstall
  }

  private var activated: Bool {
    usesFirstSessionTrial && UserDefaults.standard.bool(forKey: Self.activatedKey)
  }

  var shouldOfferPurchaseDuringSetup: Bool {
    !usesFirstSessionTrial && phase == .dormant && !offerAutoPresented && !postTrialSheetShown
  }

  var firstDrawingDate: String? {
    UserDefaults.standard.string(forKey: Self.firstDrawingDateKey)
  }

  func finishedSetup(firstDrawing: CalendarDate?) {
    Self.recordStickerCohort(defaults: .standard, remote: cloudStore.dictionaryRepresentation,
                             firstDrawing: firstDrawing != nil)
    syncStickerCohort()
    if usesFirstSessionTrial, !activated, firstDrawingDate == nil, let firstDrawing {
      UserDefaults.standard.set(firstDrawing.dateString, forKey: Self.firstDrawingDateKey)
    }
    bumpState()
  }

  var needsActivation: Bool { usesFirstSessionTrial && !activated && phase == .dormant }

  var manualInvitation: TrialInvitation? {
    Self.manualInvitation(phase: phase, activated: activated)
  }

  nonisolated static func manualInvitation(phase: TrialFunnelPhase, activated: Bool) -> TrialInvitation? {
    switch phase {
    case .stickerOffer: .stickerPack
    case .dormant where activated: .settings
    case .offerAvailable: .banner
    default: nil
    }
  }

  func calendarDidShowDoodle() {
    guard usesFirstSessionTrial, !activated, phase == .dormant else { return }
    UserDefaults.standard.set(true, forKey: Self.activatedKey)
    AnalyticsManager.shared.track(.firstDoodleOnCalendar)
    bumpState()
  }

  nonisolated static func traceEvent(phase: TrialFunnelPhase, claimed: Bool) -> AnalyticsManager.Event? {
    switch phase {
    case .converted: .paidAutoTraceCompleted
    case .trialActive where claimed: .trialAutoTraceCompleted
    default: nil
    }
  }

  func recordCompletedTrace() {
    guard let event = Self.traceEvent(phase: phase, claimed: isTrialClaimed) else { return }
    let key = event == .paidAutoTraceCompleted ? Self.paidTraceCompletedKey : Self.traceCompletedKey
    guard !UserDefaults.standard.bool(forKey: key) else { return }
    UserDefaults.standard.set(true, forKey: key)
    cloudStore.set(true, forKey: key)
    AnalyticsManager.shared.track(event)
  }

  nonisolated static func canSuggestTrace(phase: TrialFunnelPhase, defaults: UserDefaults) -> Bool {
    guard defaults.object(forKey: StickerTrial.startKey) == nil,
          phase == .trialActive, defaults.bool(forKey: firstSessionKey), !defaults.bool(forKey: legacyInstallKey),
          let claim = defaults.object(forKey: "claimed_trial_start_date") as? Date else { return false }
    return claim == defaults.object(forKey: firstClaimKey) as? Date
  }

  var isLegacyInstall: Bool {
    UserDefaults.standard.bool(forKey: Self.legacyInstallKey)
  }

  // MARK: - Derived State

  private var claimWindowEnd: Date? {
    get { UserDefaults.standard.object(forKey: Self.claimWindowEndKey) as? Date }
    set {
      if Self.recordClaimWindow(newValue, defaults: .standard), let newValue {
        cloudStore.set(newValue, forKey: Self.firstWindowKey)
      }
      if let newValue {
        cloudStore.set(newValue, forKey: Self.claimWindowEndKey)
        cloudStore.synchronize()
      }
    }
  }

  private var verifiedPurchases = VerifiedTrialPurchases()

  func recordVerifiedPurchase(_ transaction: Transaction) {
    verifiedPurchases.record(transaction, id: transaction.id, now: Date())
    bumpState()
  }

  var isPaid: Bool {
    let store = StoreKitManager.shared
    let now = Date()
    return SubscriptionManager.shared.isSubscribed || verifiedPurchases.blocksTrial(at: now)
      || store.hasLifetimePurchase || (store.hasActiveSubscription && (store.subscriptionPeriod.accessEnd ?? .distantFuture) > now)
  }

  private var snapshot: TrialFunnelSnapshot {
    let grace = GracePeriodManager.shared
    return TrialFunnelSnapshot(
      isSubscribed: isPaid,
      isLegacyInstall: isLegacyInstall,
      legacyStart: grace.gracePeriodStartDate,
      claimedTrialStart: grace.originalClaimStartDate,
      claimWindowEnd: claimWindowEnd,
      doodleCount: lastKnownDoodleCount,
      freeLimit: SubscriptionManager.freeJoodlesAllowed,
      now: Date(),
      stickerTrial: grace.stickerTrial
    )
  }

  var phase: TrialFunnelPhase { Self.resolvePhase(snapshot) }

  /// Whether the claim paywall is a valid surface right now (auto-present,
  /// Settings banner, or the canvas limit gate).
  var isClaimOfferAvailable: Bool {
    switch phase {
    case .offerAvailable, .claimWindow: return true
    default: return false
    }
  }

  /// Gates LimitedTimeOfferManager: the 50%-off window may only exist once
  /// the trial question is settled (ended or forfeited).
  var isEligibleForPostTrialOffer: Bool {
    if case .postTrial = phase { return true }
    return false
  }

  var isTrialClaimed: Bool {
    GracePeriodManager.shared.claimedTrialStartDate != nil
  }

  // MARK: - Auto-presentation

  private var offerAutoPresented: Bool {
    get { UserDefaults.standard.bool(forKey: Self.offerAutoPresentedKey) }
    set {
      UserDefaults.standard.set(newValue, forKey: Self.offerAutoPresentedKey)
      if usesFirstSessionTrial {
        UserDefaults.standard.set(newValue, forKey: Self.firstLimitKey)
        cloudStore.set(newValue, forKey: Self.firstLimitKey)
      }
      cloudStore.set(newValue, forKey: Self.offerAutoPresentedKey)
      cloudStore.synchronize()
    }
  }

  private var postTrialSheetShown: Bool {
    Self.hasPresented(postTrialReason, defaults: .standard)
  }

  nonisolated static func hasPresented(_ reason: TrialFunnelPhase.PostTrialReason?, defaults: UserDefaults) -> Bool {
    switch reason {
    case .trialEnded: return defaults.bool(forKey: Self.endedKey)
    case .offerExpired:
      return defaults.bool(forKey: expiredKey) || defaults.bool(forKey: endedKey)
        || defaults.bool(forKey: postTrialSheetShownKey)
    case nil:
      return defaults.bool(forKey: Self.endedKey) || defaults.bool(forKey: Self.expiredKey)
        || defaults.bool(forKey: Self.postTrialSheetShownKey)
    }
  }

  func updateDoodleCount(_ count: Int) {
    guard lastKnownDoodleCount != count else { return }
    lastKnownDoodleCount = count
    bumpState()
  }

  var automaticInvitation: TrialInvitation? {
    guard UserDefaults.standard.bool(forKey: "hasCompletedOnboarding") else { return nil }
    let phase = phase
    if phase == .stickerOffer && !LaunchModalCoordinator.shared.canOfferPurchase(
      trialEnd: GracePeriodManager.shared.gracePeriodExpirationDate
    ) { return nil }
    return TrialInvitation.automatic(phase: phase, activated: activated,
      invited: UserDefaults.standard.bool(forKey: Self.invitedKey), limitShown: offerAutoPresented,
      stickerInvited: UserDefaults.standard.bool(forKey: StickerTrial.invitedKey))
  }

  func canPresent(_ invitation: TrialInvitation) -> Bool {
    if invitation == .stickerPack { return phase == .stickerOffer }
    return invitation.isEarly ? manualInvitation == .settings : isClaimOfferAvailable
  }

  func markPresented(_ invitation: TrialInvitation) {
    if invitation == .stickerPack {
      UserDefaults.standard.set(true, forKey: StickerTrial.invitedKey)
      cloudStore.set(true, forKey: StickerTrial.invitedKey)
      cloudStore.synchronize()
    } else if invitation.isEarly {
      UserDefaults.standard.set(true, forKey: Self.invitedKey)
      cloudStore.set(true, forKey: Self.activatedKey)
      cloudStore.set(true, forKey: Self.invitedKey)
      cloudStore.synchronize()
    } else if phase == .offerAvailable {
      offerAutoPresented = true
    }
    AnalyticsManager.shared.track(.trialOfferShown, properties: [.source: invitation.rawValue])
    bumpState()
  }

  var canAutomaticallyOfferPurchase: Bool {
    LaunchModalCoordinator.shared.canOfferPurchase(trialEnd: GracePeriodManager.shared.gracePeriodExpirationDate)
  }

  var shouldPresentPostTrialSheet: Bool {
    guard canAutomaticallyOfferPurchase else { return false }
    guard !postTrialSheetShown else { return false }
    guard UserDefaults.standard.bool(forKey: "hasCompletedOnboarding") else { return false }
    return isEligibleForPostTrialOffer
  }

  var postTrialReason: TrialFunnelPhase.PostTrialReason? {
    if case .postTrial(let reason) = phase { return reason }
    return nil
  }

  func markPostTrialSheetShown() {
    guard let postTrialReason else { return }
    LaunchModalCoordinator.shared.paidOfferDidAppear()
    let key = postTrialReason == .trialEnded ? Self.endedKey : Self.expiredKey
    UserDefaults.standard.set(true, forKey: key)
    cloudStore.set(true, forKey: key)
    cloudStore.synchronize()
    bumpState()
  }

  // MARK: - Actions

  nonisolated static func recordClaimOrigin(_ date: Date, defaults: UserDefaults) -> Bool {
    recordOrigin(date, key: firstClaimKey, pending: pendingClaimKey, defaults: defaults)
  }

  nonisolated static func recordClaimWindow(_ end: Date?, defaults: UserDefaults) -> Bool {
    defaults.set(end, forKey: claimWindowEndKey)
    guard let end else { return false }
    return recordOrigin(end, key: firstWindowKey, pending: pendingWindowKey, defaults: defaults)
  }

  private nonisolated static func recordOrigin(_ date: Date, key: String, pending: String, defaults: UserDefaults) -> Bool {
    guard !defaults.bool(forKey: legacyInstallKey) else { return false }
    if defaults.bool(forKey: pendingOriginKey) {
      defaults.set(date, forKey: pending)
      return false
    }
    guard defaults.bool(forKey: firstSessionKey) else { return false }
    defaults.set(date, forKey: key)
    return true
  }

  func claimTrial(from invitation: TrialInvitation) -> Bool {
    reconcileWithCloud()
    guard canPresent(invitation) else { return false }
    guard GracePeriodManager.shared.claimTrial(stickerPack: invitation == .stickerPack) else {
      refresh()
      return false
    }
    windowExpiryTimer?.invalidate()
    AnalyticsManager.shared.track(.trialClaimed, properties: [.source: invitation.rawValue])
    WidgetHelper.shared.updateSubscriptionStatus()
    bumpState()
    return true
  }

  func handleClaimSheetDismissed(presenter: UUID) {
    reconcileWithCloud()
    guard let invitation = LaunchModalCoordinator.shared.dismissClaim(presenter: presenter),
          canPresent(invitation) else { return }
    AnalyticsManager.shared.track(.trialOfferDismissed, properties: [.source: invitation.rawValue])
    guard invitation.startsCountdown(in: phase) else { return }
    claimWindowEnd = Date().addingTimeInterval(Self.claimWindowDuration)
    scheduleWindowExpiryTick()
    bumpState()
  }

  // MARK: - Refresh

  /// Re-evaluates state on launch/foreground so time-driven transitions
  /// (window expiry, trial end) surface without user interaction.
  func refresh() {
    scheduleWindowExpiryTick()
    bumpState()
  }

  private func bumpState() {
    stateVersion += 1
  }

  /// Fires exactly at the claim window's expiry instant so the Settings
  /// banner disappears live rather than on the next interaction.
  private func scheduleWindowExpiryTick() {
    windowExpiryTimer?.invalidate()
    windowExpiryTimer = nil
    guard let end = claimWindowEnd, !isTrialClaimed else { return }
    let interval = end.timeIntervalSinceNow
    guard interval > 0 else { return }
    windowExpiryTimer = Timer.scheduledTimer(withTimeInterval: interval, repeats: false) { [weak self] _ in
      Task { @MainActor [weak self] in
        self?.bumpState()
        AnalyticsManager.shared.track(.trialOfferExpired)
      }
    }
  }

  @objc private func cloudStoreDidChange(_ notification: Notification) {
    Task { @MainActor in
      reconcileWithCloud()
      refresh()
    }
  }

  /// Cross-device / reinstall reconciliation. Earliest window end wins (a
  /// reinstall can't restart the countdown); a higher cloud free limit wins
  /// (a legacy user reinstalling before KVS syncs must get 30 back, never 7).
  nonisolated static func reconcileCohort(defaults: UserDefaults, remote: [String: Any], now: Date = Date()) {
    for (key, origin, _) in datedOrigins {
      let dates = [defaults.object(forKey: key), remote[key], remote[origin]].compactMap { $0 as? Date }
      if let earliest = dates.min(), earliest != defaults.object(forKey: key) as? Date {
        defaults.set(earliest, forKey: key)
      }
      if let date = remote[origin] as? Date, date == defaults.object(forKey: key) as? Date {
        defaults.set(date, forKey: origin)
      }
    }
    for key in [endedKey, expiredKey, postTrialSheetShownKey, offerAutoPresentedKey, firstLimitKey] where remote[key] as? Bool == true {
      defaults.set(true, forKey: key)
    }
    if defaults.bool(forKey: firstLimitKey) { defaults.set(true, forKey: offerAutoPresentedKey) }
    if remote[activatedKey] as? Bool == true || remote[invitedKey] as? Bool == true {
      defaults.set(true, forKey: activatedKey)
      defaults.set(true, forKey: invitedKey)
    }

    let provenance = datedOrigins.flatMap { [$0.date, $0.origin] } + [offerAutoPresentedKey, firstLimitKey]
    let history = remote.filter { !provenance.contains($0.key) }
    let candidate = defaults.bool(forKey: firstSessionKey) || defaults.bool(forKey: pendingOriginKey)
    let eligible = candidate && !defaults.bool(forKey: legacyInstallKey) && isFirstSessionInstall(local: [:], remote: history)
    var restored: [String: Any] = [:]
    for key in provenance { restored[key] = defaults.object(forKey: key) }
    for (key, origin, local) in datedOrigins {
      guard let date = defaults.object(forKey: local) as? Date else { continue }
      if eligible, date == restored[key] as? Date {
        restored[origin] = date
      } else {
        defaults.removeObject(forKey: local)
      }
    }
    let pending = eligible && !isFirstSessionInstall(local: [:], remote: restored)
    if eligible && !pending {
      for (_, origin, local) in datedOrigins {
        guard let date = defaults.object(forKey: local) as? Date else { continue }
        defaults.set(date, forKey: origin)
        defaults.removeObject(forKey: local)
      }
    }
    defaults.set(pending, forKey: pendingOriginKey)
    defaults.set(eligible && !pending, forKey: firstSessionKey)

    if defaults.bool(forKey: postTrialSheetShownKey),
       !defaults.bool(forKey: endedKey), !defaults.bool(forKey: expiredKey),
       let claim = defaults.object(forKey: "claimed_trial_start_date") as? Date {
      let ended = claim.addingTimeInterval(GracePeriodManager.gracePeriodDuration) <= now
      defaults.set(true, forKey: ended ? endedKey : expiredKey)
    }
  }

  private func reconcileWithCloud() {
    let defaults = UserDefaults.standard

    Self.reconcileStickerTrial(defaults: defaults, remote: cloudStore.dictionaryRepresentation)
    let cloudLimit = Int(cloudStore.longLong(forKey: Self.freeJoodleLimitKey))
    if cloudLimit > defaults.integer(forKey: Self.freeJoodleLimitKey) {
      defaults.set(cloudLimit, forKey: Self.freeJoodleLimitKey)
      if cloudLimit >= SubscriptionManager.legacyFreeJoodlesAllowed {
        defaults.set(true, forKey: Self.legacyInstallKey)
      }
      print("☁️ [Funnel] Free limit raised from iCloud KVS: \(cloudLimit)")
    }

    if cloudStore.object(forKey: "grace_period_start_date") != nil {
      defaults.set(true, forKey: Self.legacyInstallKey)
      defaults.set(max(SubscriptionManager.legacyFreeJoodlesAllowed, SubscriptionManager.freeJoodlesAllowed),
                   forKey: Self.freeJoodleLimitKey)
    }
    Self.reconcileCohort(defaults: defaults, remote: cloudStore.dictionaryRepresentation)
    if usesFirstSessionTrial {
      for (key, origin, _) in Self.datedOrigins {
        guard let date = defaults.object(forKey: origin) as? Date,
              date == defaults.object(forKey: key) as? Date,
              date != cloudStore.object(forKey: origin) as? Date else { continue }
        cloudStore.set(date, forKey: origin)
      }
    }
    if let end = claimWindowEnd, end < (cloudStore.object(forKey: Self.claimWindowEndKey) as? Date ?? .distantFuture) {
      cloudStore.set(end, forKey: Self.claimWindowEndKey)
    }
    syncStickerCohort()
    for key in [StickerTrial.invitedKey, Self.endedKey, Self.expiredKey, Self.paidTraceCompletedKey, Self.postTrialSheetShownKey,
                Self.offerAutoPresentedKey, Self.invitedKey, Self.traceCompletedKey] {
      if cloudStore.bool(forKey: key) {
        defaults.set(true, forKey: key)
      } else if defaults.bool(forKey: key) {
        cloudStore.set(true, forKey: key)
      }
    }
  }

  private func syncStickerCohort() {
    let defaults = UserDefaults.standard
    if defaults.bool(forKey: StickerTrial.upgradeKey), !cloudStore.bool(forKey: StickerTrial.eligibleKey) {
      cloudStore.set(true, forKey: StickerTrial.eligibleKey)
    }
    if let session = defaults.object(forKey: StickerTrial.firstSessionKey) as? Date,
       session < (cloudStore.object(forKey: StickerTrial.firstSessionKey) as? Date ?? .distantFuture) {
      cloudStore.set(session, forKey: StickerTrial.firstSessionKey)
    }
  }

  // MARK: - Debug / Testing

  /// Wipes all funnel state. Available in all builds so TestFlight/sandbox
  /// reviewer flows can restart the funnel, mirroring resetGracePeriod().
  func resetFunnelState() {
    guard AppEnvironment.isActuallyNonProduction else { return }
    let defaults = UserDefaults.standard
    defaults.set(false, forKey: StickerTrial.eligibleKey)
    defaults.removeObject(forKey: StickerTrial.upgradeKey)
    defaults.removeObject(forKey: StickerTrial.localBackupKey)
    defaults.removeObject(forKey: StickerTrial.firstSessionKey)
    cloudStore.removeObject(forKey: StickerTrial.firstSessionKey)
    cloudStore.removeObject(forKey: StickerTrial.eligibleKey)
    defaults.removeObject(forKey: Self.firstDrawingDateKey)
    defaults.removeObject(forKey: Self.pendingClaimKey)
    defaults.removeObject(forKey: Self.pendingWindowKey)
    for key in [StickerTrial.invitedKey, Self.endedKey, Self.expiredKey, Self.firstSessionKey, Self.pendingOriginKey, Self.firstLimitKey, Self.firstClaimKey,
                Self.firstWindowKey, Self.paidTraceCompletedKey, Self.activatedKey, Self.invitedKey,
                Self.traceCompletedKey, Self.claimWindowEndKey, Self.offerAutoPresentedKey, Self.postTrialSheetShownKey] {
      defaults.removeObject(forKey: key)
      cloudStore.removeObject(forKey: key)
    }
    cloudStore.synchronize()
    lastKnownDoodleCount = 0
    windowExpiryTimer?.invalidate()
    bumpState()
    print("🔄 [Funnel] Trial offer state reset")
  }

  func restartOnboarding() {
    guard AppEnvironment.isActuallyNonProduction else { return }
    LimitedTimeOfferManager.shared.debugClearAllState()
    LaunchModalCoordinator.shared.resetForDebug()
    applyDebugScenario(.freshNewInstall, currentDoodleCount: 0)
    UserDefaults.standard.removeObject(forKey: "isRevisitFromSettings")
    UserDefaults.standard.set(false, forKey: "hasCompletedOnboarding")
  }

  /// Applies a canonical funnel state for the Developer console: wipes all
  /// trial/claim/review state first, then layers exactly what the scenario
  /// needs. Runtime-gated (not #if DEBUG) so TestFlight builds can run
  /// reviewer flows, mirroring GracePeriodManager.resetGracePeriod().
  ///
  /// Launch-time sheets (claim auto-present, post-trial sheet) fire on the
  /// next cold launch — the console's footer tells the tester to relaunch.
  func applyDebugScenario(_ scenario: FunnelDebugScenario, currentDoodleCount: Int) {
    guard AppEnvironment.isActuallyNonProduction else { return }
    let defaults = UserDefaults.standard
    let grace = GracePeriodManager.shared
    let day: TimeInterval = 24 * 60 * 60

    // Clean slate: trial dates, claim window, one-shots, review flags.
    grace.resetGracePeriod()
    resetFunnelState()
    defaults.set(false, forKey: Self.firstSessionKey)
    ReviewRequestManager.shared.resetForTesting()
    defaults.set(true, forKey: "hasCompletedOnboarding")

    switch scenario {
    case .freshNewInstall:
      applyDebugCohort(legacy: false)
      defaults.set(true, forKey: Self.firstSessionKey)
      cloudStore.removeObject(forKey: Self.freeJoodleLimitKey)
      cloudStore.synchronize()

    case .atDoodleLimit:
      // Lower the limit to the doodles already drawn so the offer is due
      // immediately (or after the very next doodle when none exist yet) —
      // this exercises the real limit-hit trigger, not a shortcut.
      applyDebugCohort(legacy: false, limitOverride: max(1, currentDoodleCount))

    case .claimWindowActive:
      applyDebugCohort(legacy: false, limitOverride: max(1, currentDoodleCount))
      defaults.set(true, forKey: Self.offerAutoPresentedKey)
      claimWindowEnd = Date().addingTimeInterval(12 * 60 * 60)

    case .claimWindowExpired:
      applyDebugCohort(legacy: false, limitOverride: max(1, currentDoodleCount))
      defaults.set(true, forKey: Self.offerAutoPresentedKey)
      claimWindowEnd = Date().addingTimeInterval(-60)

    case .trialActiveDay2:
      applyDebugCohort(legacy: false)
      grace.setClaimedTrialStart(Date().addingTimeInterval(-1 * day))

    case .trialEndingSoon:
      applyDebugCohort(legacy: false)
      grace.setClaimedTrialStart(Date().addingTimeInterval(-(GracePeriodManager.gracePeriodDuration - 120)))

    case .trialEnded:
      applyDebugCohort(legacy: false)
      grace.setClaimedTrialStart(Date().addingTimeInterval(-8 * day))

    case .legacyWinback:
      applyDebugCohort(legacy: true)
      grace.setGracePeriodStart(Date().addingTimeInterval(-30 * day))

    case .legacyMidTrial:
      applyDebugCohort(legacy: true)
      grace.setGracePeriodStart(Date().addingTimeInterval(-2 * day))
    }

    scheduleWindowExpiryTick()
    bumpState()
    print("🧪 [Funnel] Debug scenario applied: \(scenario.rawValue)")
  }

  /// Writes the cohort flags (legacy vs new install) and the free doodle
  /// limit to both stores, as the real migration would have.
  private func applyDebugCohort(legacy: Bool, limitOverride: Int? = nil) {
    let limit = limitOverride
      ?? (legacy ? SubscriptionManager.legacyFreeJoodlesAllowed : SubscriptionManager.baseFreeJoodlesAllowed)
    let defaults = UserDefaults.standard
    defaults.set(legacy, forKey: Self.legacyInstallKey)
    defaults.set(limit, forKey: Self.freeJoodleLimitKey)
    defaults.set(2, forKey: Self.migrationVersionKey)
    cloudStore.set(Int64(limit), forKey: Self.freeJoodleLimitKey)
    cloudStore.synchronize()
  }
}
