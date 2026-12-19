import Foundation
import SwiftData
import Testing
@testable import Joodle

@MainActor
struct StickerTrialTests {
  private let now = Date(timeIntervalSince1970: 1_800_000_000)
  private let day: TimeInterval = 86_400

  private func snapshot(isLegacyInstall: Bool = false, claimedTrialStart: Date? = nil,
                        claimWindowEnd: Date? = nil, doodleCount: Int = 0) -> TrialFunnelSnapshot {
    TrialFunnelSnapshot(isSubscribed: false, isLegacyInstall: isLegacyInstall, legacyStart: nil,
                        claimedTrialStart: claimedTrialStart, claimWindowEnd: claimWindowEnd,
                        doodleCount: doodleCount, freeLimit: 7, now: now)
  }

  @Test(arguments: ["hasCompletedOnboarding", "subscriptionProductID",
                    "claimed_trial_start_date", "trial_claim_window_end", "first_calendar_invited",
                    "first_session_claim_date", "trial_ended_sheet_shown", "offer_expired_sheet_shown"])
  func existingFreeIncludesPriorAndRestoredHistory(key: String) throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(true, forKey: key)
    TrialOfferManager.reconcileStickerTrial(defaults: defaults, remote: [:])
    #expect(defaults.bool(forKey: StickerTrial.eligibleKey))
    defaults.removePersistentDomain(forName: suite)
    TrialOfferManager.reconcileStickerTrial(defaults: defaults, remote: [:])
    #expect(!defaults.bool(forKey: StickerTrial.eligibleKey))
    TrialOfferManager.reconcileStickerTrial(defaults: defaults, remote: [key: true])
    #expect(defaults.bool(forKey: StickerTrial.eligibleKey))
  }

  @Test func newInstallDoesNotBecomeExistingOnRelaunchOrCloudEcho() throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    TrialOfferManager.reconcileStickerTrial(defaults: defaults, remote: [:])
    defaults.set(true, forKey: "hasCompletedOnboarding")
    defaults.set(2, forKey: "conversion_funnel_version")
    defaults.set(now, forKey: "claimed_trial_start_date")
    defaults.set(true, forKey: "first_calendar_invited")
    TrialOfferManager.reconcileStickerTrial(defaults: defaults, remote: [
      "first_calendar_invited": true, "claimed_trial_start_date": now])
    #expect(!defaults.bool(forKey: StickerTrial.eligibleKey))
    TrialOfferManager.reconcileStickerTrial(defaults: defaults, remote: [
      "claimed_trial_start_date": now.addingTimeInterval(-day), StickerTrial.invitedKey: true])
    #expect(defaults.bool(forKey: StickerTrial.eligibleKey))
    #expect(defaults.bool(forKey: StickerTrial.invitedKey))
  }

  @Test func stickerOfferWaitsForFreeVisitAndRemainsInSettings() {
    let coordinator = LaunchModalCoordinator()
    coordinator.beginVisit(at: now.addingTimeInterval(-1))
    for var state in [snapshot(), snapshot(isLegacyInstall: true), snapshot(doodleCount: 7),
                      snapshot(claimedTrialStart: now.addingTimeInterval(-7 * day)),
                      snapshot(claimWindowEnd: now)] {
      state.stickerTrial.eligible = true
      #expect(TrialOfferManager.resolvePhase(state) == .stickerOffer)
      state.isSubscribed = true
      #expect(TrialOfferManager.resolvePhase(state) == .converted)
    }
    var active = snapshot(claimedTrialStart: now.addingTimeInterval(-6 * day))
    active.stickerTrial.eligible = true
    #expect(TrialOfferManager.resolvePhase(active) == .trialActive)
    active.claimedTrialStart = nil
    active.legacyStart = now
    #expect(TrialOfferManager.resolvePhase(active) == .trialActive)
    #expect(!coordinator.canOfferPurchase(trialEnd: now))
    coordinator.beginVisit(at: now)
    #expect(coordinator.canOfferPurchase(trialEnd: now))
    #expect(TrialInvitation.automatic(phase: .stickerOffer, activated: false, invited: true, limitShown: true) == .stickerPack)
    #expect(TrialInvitation.automatic(phase: .stickerOffer, activated: false, invited: true, limitShown: true, stickerInvited: true) == nil)
    #expect(TrialOfferManager.manualInvitation(phase: .stickerOffer, activated: false) == .stickerPack)
    #expect(!TrialInvitation.stickerPack.startsCountdown(in: .stickerOffer))
  }

  @Test func stickerGrantRequiresFreeAndUnclaimedAtCommit() throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    func claim(paid: Bool = false, priorEnd: Date? = nil, remote: Date? = nil) -> Bool {
      StickerTrial.claim(defaults: defaults, remoteStart: remote, paid: paid, priorEnd: priorEnd, now: now)
    }
    #expect(!claim())
    defaults.set(true, forKey: StickerTrial.eligibleKey)
    #expect(!claim(paid: true))
    #expect(!claim(priorEnd: now.addingTimeInterval(1)))
    #expect(claim(priorEnd: now))
    #expect(!claim())
    #expect(defaults.object(forKey: StickerTrial.startKey) as? Date == now)
    defaults.removeObject(forKey: StickerTrial.startKey)
    let restored = now.addingTimeInterval(-day)
    #expect(!claim(remote: restored))
    #expect(defaults.object(forKey: StickerTrial.startKey) as? Date == restored)
    var state = snapshot(isLegacyInstall: true)
    state.stickerTrial.eligible = true
    state.legacyStart = now.addingTimeInterval(1)
    #expect(TrialOfferManager.resolvePhase(state) == .trialPending)
    state.stickerTrial.start = now.addingTimeInterval(1)
    #expect(TrialOfferManager.resolvePhase(state) == .trialPending)
  }

  @Test(arguments: [true, false])
  func stickerClaimConvergesWithoutChangingOldHistory(localEarlier: Bool) throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let old = now.addingTimeInterval(-30 * day)
    let earlier = now.addingTimeInterval(-day)
    let end = earlier.addingTimeInterval(7 * day)
    defaults.set(old, forKey: "claimed_trial_start_date")
    defaults.set(localEarlier ? earlier : now, forKey: StickerTrial.startKey)
    var state = snapshot(claimedTrialStart: old)
    state.stickerTrial = StickerTrial.read(defaults: defaults, remoteStart: localEarlier ? now : earlier, now: now)
    #expect(state.stickerTrial.start == earlier)
    #expect(defaults.object(forKey: "claimed_trial_start_date") as? Date == old)
    #expect(TrialOfferManager.resolvePhase(state) == .trialActive)
    #expect(!GracePeriodManager.hasAccess(start: earlier, now: earlier.addingTimeInterval(-1)))
    let status = WidgetHelper.subscriptionStatus(paid: false, lifetime: false, paidEnd: nil, trialEnd: end, now: now)
    for time in [end.addingTimeInterval(-1), end, end.addingTimeInterval(1)] {
      state.now = time
      state.stickerTrial = StickerTrial.read(defaults: defaults, remoteStart: nil, now: time)
      #expect((TrialOfferManager.resolvePhase(state) == .trialActive) == status.allowsAccess(at: time))
      #expect(GracePeriodManager.hasAccess(start: earlier, now: time) == status.allowsAccess(at: time))
    }
    state.now = now
    state.stickerTrial = StickerTrial.read(defaults: defaults, remoteStart: now, now: now)
    #expect(state.stickerTrial.start == earlier)
    #expect(TrialOfferManager.resolvePhase(state) == .postTrial(reason: .trialEnded))
    #expect(TrialOfferManager.manualInvitation(phase: TrialOfferManager.resolvePhase(state), activated: true) == nil)
  }

  @Test func openOriginalCountdownRemainsClaimableWithoutAnAutomaticInvitation() {
    let end = now.addingTimeInterval(1)
    var state = snapshot(claimWindowEnd: end)
    state.stickerTrial.eligible = true
    let phase = TrialOfferManager.resolvePhase(state)
    #expect(phase == .claimWindow(end: end))
    #expect(TrialInvitation.automatic(phase: phase, activated: true, invited: false, limitShown: false) == nil)
    state.now = end
    #expect(TrialOfferManager.resolvePhase(state) == .stickerOffer)
    state.claimedTrialStart = now
    #expect(TrialOfferManager.resolvePhase(state) == .trialActive)
    state.now = now.addingTimeInterval(day * 7)
    #expect(TrialOfferManager.resolvePhase(state) == .stickerOffer)
  }

  @Test func aLateOriginalClaimWindowSurvivesStickerTrialExpiry() {
    let stickerEnd = now.addingTimeInterval(7 * day)
    let originalWindowEnd = now.addingTimeInterval(9 * day)
    var state = snapshot(claimWindowEnd: originalWindowEnd)
    state.stickerTrial = StickerTrial(eligible: true, start: now)
    state.now = stickerEnd.addingTimeInterval(-1)
    #expect(TrialOfferManager.resolvePhase(state) == .trialActive)
    func canClaimOriginal(_ snapshot: TrialFunnelSnapshot) -> Bool {
      TrialAccess(original: snapshot.claimedTrialStart, legacy: snapshot.legacyStart,
                  sticker: snapshot.stickerTrial, now: snapshot.now).canClaimOriginal
    }
    #expect(!canClaimOriginal(state))

    state.now = stickerEnd
    state.stickerTrial.expired = true
    #expect(TrialOfferManager.resolvePhase(state) == .claimWindow(end: originalWindowEnd))
    #expect(canClaimOriginal(state))
    var claimed = state
    claimed.claimedTrialStart = stickerEnd
    #expect(TrialOfferManager.resolvePhase(claimed) == .trialActive)
    #expect(!canClaimOriginal(claimed))
    state.now = originalWindowEnd
    #expect(TrialOfferManager.resolvePhase(state) == .postTrial(reason: .trialEnded))
  }

  @Test(arguments: [true, false])
  func originalAndStickerClaimsKeepIndependentDeadlines(stickerFirst: Bool) throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let original = now.addingTimeInterval(2 * day)
    let firstEnd = now.addingTimeInterval(7 * day)
    let lastEnd = now.addingTimeInterval(9 * day)
    let merged = now.addingTimeInterval(3 * day)
    defaults.set(true, forKey: StickerTrial.eligibleKey)
    for sticker in [stickerFirst, !stickerFirst] {
      if sticker {
        _ = StickerTrial.read(defaults: defaults, remoteStart: now, now: merged)
      } else {
        TrialOfferManager.reconcileCohort(defaults: defaults, remote: ["claimed_trial_start_date": original], now: merged)
      }
    }
    let restored = try #require(defaults.object(forKey: "claimed_trial_start_date") as? Date)
    #expect(restored == original)
    let reminders = TrialReminderDelivery(remove: {})
    for time in [merged, firstEnd, lastEnd.addingTimeInterval(-1), lastEnd] {
      var state = snapshot(claimedTrialStart: restored)
      state.now = time
      state.stickerTrial = StickerTrial.read(defaults: defaults, remoteStart: nil, now: time)
      let access = TrialAccess(original: restored, legacy: nil, sticker: state.stickerTrial, now: time)
      let phase = TrialOfferManager.resolvePhase(state)
      let widget = WidgetHelper.subscriptionStatus(paid: false, lifetime: false, paidEnd: nil, trialEnd: access.activeEnd, now: time)
      #expect(access.activeEnd == (time < lastEnd ? lastEnd : nil))
      #expect(access.daysRemaining == Int(ceil(lastEnd.timeIntervalSince(time) / day)))
      #expect(widget.allowsAccess(at: time) == (time < lastEnd))
      #expect(phase == (time < lastEnd ? .trialActive : .postTrial(reason: .trialEnded)))
      #expect(TrialInvitation.automatic(phase: phase, activated: true, invited: false, limitShown: false) == nil)
      #expect(!StickerTrial.claim(defaults: defaults, remoteStart: nil, paid: false, priorEnd: access.activeEnd, now: time))
      if let start = access.activeStart {
        #expect(reminders.begin(start: start, now: time)?.fireDate == (time < firstEnd ? firstEnd : nil))
      }
    }
  }

  @Test func activePastAndFutureWindowsResolveIndependently() {
    func date(_ days: Int) -> Date { now.addingTimeInterval(Double(days) * day) }
    for (original, sticker, active, pending) in [
      (-10, -8, nil, nil), (-8, -4, -4, nil), (-2, -8, -2, nil),
      (-5, -1, -1, nil), (-1, -5, -1, nil), (0, 0, 0, nil),
      (1, -4, -4, 1), (-4, 1, -4, 1), (-6, 2, -6, 2),
      (2, -7, nil, 2), (-7, 1, nil, 1), (2, 1, nil, 1)
    ] as [(Int, Int, Int?, Int?)] {
      var state = snapshot(claimedTrialStart: date(original))
      state.stickerTrial = StickerTrial(eligible: true, start: date(sticker))
      let access = TrialAccess(original: date(original), legacy: nil, sticker: state.stickerTrial, now: now)
      #expect(access.activeStart == active.map(date))
      #expect(access.pendingStart == pending.map(date))
      #expect(access.nextChange == [active.map { date($0 + 7) }, pending.map(date)].compactMap { $0 }.min())
      let expected: TrialFunnelPhase = active != nil ? .trialActive : pending != nil ? .trialPending : .postTrial(reason: .trialEnded)
      #expect(TrialOfferManager.resolvePhase(state) == expected)
    }
  }

  @Test(arguments: [true, false])
  func modernFirstSessionSurvivesBlankDefaultsAndDelayedCloudHistory(markerFirst: Bool) throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(2, forKey: "conversion_funnel_version")
    defaults.set(7, forKey: "free_joodle_limit")
    defaults.set(false, forKey: "funnel_is_legacy_install")
    defaults.set(true, forKey: TrialOfferManager.firstSessionKey)
    TrialOfferManager.reconcileStickerTrial(defaults: defaults, remote: [:])
    #expect(!defaults.bool(forKey: StickerTrial.eligibleKey))
    TrialOfferManager.recordStickerCohort(defaults: defaults, remote: [:], firstDrawing: true, now: now)
    let marker = try #require(defaults.object(forKey: StickerTrial.firstSessionKey) as? Date)
    let provenance = [StickerTrial.firstSessionKey: marker]
    let end = now.addingTimeInterval(3 * day)
    let histories: [[String: Any]] = [
      ["first_doodle_on_calendar": true, "first_calendar_invited": true],
      ["is_cloud_sync_enabled_backup": true, "cloud_sync_was_enabled": true,
       "cloud_sync_enabled_timestamp": now.addingTimeInterval(1).timeIntervalSince1970],
      ["trial_claim_window_end": end, "first_session_window_end": end],
      ["claimed_trial_start_date": now, "first_session_claim_date": now]
    ]
    for history in histories {
      defaults.removePersistentDomain(forName: suite)
      defaults.set(true, forKey: TrialOfferManager.firstSessionKey)
      for remote in markerFirst ? [provenance, history] : [history, provenance] {
        TrialOfferManager.reconcileStickerTrial(defaults: defaults, remote: remote)
        TrialOfferManager.reconcileCohort(defaults: defaults, remote: remote, now: now)
      }
      TrialOfferManager.recordStickerCohort(defaults: defaults, remote: history, firstDrawing: false)
      #expect(!defaults.bool(forKey: StickerTrial.eligibleKey))
      #expect(!defaults.bool(forKey: StickerTrial.upgradeKey))
      #expect(defaults.bool(forKey: TrialOfferManager.firstSessionKey))
    }
  }

  @Test func interruptedOnboardingKeepsItsOwnAutomaticSyncBackupOutOfHistory() throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(2, forKey: "conversion_funnel_version")
    defaults.set(7, forKey: "free_joodle_limit")
    defaults.set(true, forKey: TrialOfferManager.firstSessionKey)
    let backup = ["is_cloud_sync_enabled_backup": true]
    TrialOfferManager.reconcileStickerTrial(defaults: defaults, remote: backup)
    TrialOfferManager.recordStickerCohort(defaults: defaults, remote: backup, firstDrawing: true, now: now)
    #expect(!defaults.bool(forKey: StickerTrial.eligibleKey))
    #expect(defaults.object(forKey: StickerTrial.firstSessionKey) as? Date == now)
  }

  @Test(arguments: ["is_cloud_sync_enabled_backup", "cloud_sync_was_enabled"])
  func restoresLegacyBackupEvenAfterMigration(key: String) throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    TrialOfferManager.reconcileStickerTrial(defaults: defaults, remote: [:])
    defaults.set(2, forKey: "conversion_funnel_version")
    defaults.set(true, forKey: TrialOfferManager.firstSessionKey)
    TrialOfferManager.reconcileStickerTrial(defaults: defaults, remote: [key: true])
    #expect(defaults.bool(forKey: StickerTrial.eligibleKey))
    defaults.removePersistentDomain(forName: suite)
    defaults.set(true, forKey: "hasCompletedOnboarding")
    TrialOfferManager.reconcileStickerTrial(defaults: defaults, remote: [:])
    #expect(defaults.bool(forKey: StickerTrial.upgradeKey))
    defaults.removePersistentDomain(forName: suite)
    TrialOfferManager.reconcileStickerTrial(defaults: defaults, remote: [
      StickerTrial.eligibleKey: true, StickerTrial.firstSessionKey: now])
    #expect(defaults.bool(forKey: StickerTrial.eligibleKey))
  }

  @Test func retryAfterSavingFirstDrawingPreservesCalendarActivation() throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let schema = Schema([DayEntry.self])
    let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
    let context = ModelContext(try ModelContainer(for: schema, configurations: [config]))
    let date = CalendarDate.today()
    let data = Data("[]".utf8)
    TrialOfferManager.reconcileStickerTrial(defaults: defaults, remote: [:])
    _ = try OnboardingViewModel.persistDrawing(data, context: context, date: date, premium: false, limit: 7, onboardingDefaults: defaults)
    let retry = try OnboardingViewModel.persistDrawing(Data([9]), context: ModelContext(context.container),
      date: date, premium: false, limit: 7, onboardingDefaults: defaults)
    #expect(retry.firstDrawing == date)
    #expect(try context.fetch(SubscriptionManager.drawnDays).map(\.drawingData) == [data])
    TrialOfferManager.recordStickerCohort(defaults: defaults, remote: [:], firstDrawing: retry.firstDrawing != nil)
    #expect(!defaults.bool(forKey: StickerTrial.eligibleKey))
    #expect(TrialInvitation.automatic(phase: .dormant, activated: true, invited: false, limitShown: false) == .calendar)
  }

  @Test func existingLifetimePriceEndsAtOriginalDeadlineAndPausesDuringTrial() {
    let promo = JoodleProducts.lifetimePromo
    let end = now.addingTimeInterval(LimitedTimeOfferManager.windowHours * 3600)
    func product(_ phase: TrialFunnelPhase, at date: Date) -> String? {
      let active = LimitedTimeOfferManager.priceAvailable(phase: phase, anchor: now, now: date)
      return PaywallActions.eligibleProductID(promo, promoActive: active)
    }
    #expect(!LimitedTimeOfferManager.priceAvailable(phase: .stickerOffer, anchor: nil, now: now))
    #expect(product(.stickerOffer, at: end.addingTimeInterval(-1)) == promo)
    #expect(product(.trialActive, at: now) == nil)
    #expect(product(.converted, at: now) == nil)
    #expect(product(.stickerOffer, at: end) == nil)
    #expect(product(.postTrial(reason: .trialEnded), at: end) == nil)
  }

  @Test func relaunchAfterExpiryForcesWatermarkAndSkipsUnchangedWidgetReloads() {
    #expect(ShareCardSelectorView.includesWatermark(premium: false, enabled: false))
    #expect(ShareCardSelectorView.includesWatermark(premium: true, enabled: true))
    #expect(!ShareCardSelectorView.includesWatermark(premium: true, enabled: false))
    func status(_ end: Date?) -> WidgetSubscriptionStatus {
      WidgetHelper.subscriptionStatus(paid: false, lifetime: false, paidEnd: nil, trialEnd: end, now: now)
    }
    let first = status(now.addingTimeInterval(day))
    let later = status(now.addingTimeInterval(2 * day))
    #expect(WidgetHelper.accessChanged(from: nil, to: first))
    #expect(!WidgetHelper.accessChanged(from: first, to: status(first.expirationDate)))
    #expect(WidgetHelper.accessChanged(from: first, to: later))
    #expect(WidgetHelper.accessChanged(from: later, to: status(nil)))
    #expect(!WidgetHelper.accessChanged(from: status(nil), to: status(nil)))
  }
}
