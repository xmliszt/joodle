//
//  TrialOfferFunnelTests.swift
//  JoodleTests
//
import SwiftData
import UIKit
import Testing
import Foundation
@testable import Joodle

struct TrialOfferFunnelTests {

  private let now = Date(timeIntervalSince1970: 1_800_000_000)
  private let day: TimeInterval = 24 * 60 * 60

  private func snapshot(
    isSubscribed: Bool = false,
    isLegacyInstall: Bool = false,
    legacyStart: Date? = nil,
    claimedTrialStart: Date? = nil,
    claimWindowEnd: Date? = nil,
    doodleCount: Int = 0,
    freeLimit: Int = 7
  ) -> TrialFunnelSnapshot {
    TrialFunnelSnapshot(
      isSubscribed: isSubscribed,
      isLegacyInstall: isLegacyInstall,
      legacyStart: legacyStart,
      claimedTrialStart: claimedTrialStart,
      claimWindowEnd: claimWindowEnd,
      doodleCount: doodleCount,
      freeLimit: freeLimit,
      now: now
    )
  }

  @Test(arguments: ["conversion_funnel_version", "hasCompletedOnboarding", "subscriptionProductID",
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

  @MainActor @Test func stickerOfferWaitsForFreeVisitAndRemainsInSettings() {
    let coordinator = LaunchModalCoordinator()
    coordinator.beginVisit(at: now.addingTimeInterval(-1))
    for var state in [snapshot(), snapshot(isLegacyInstall: true), snapshot(doodleCount: 7),
                      snapshot(claimedTrialStart: now.addingTimeInterval(-7 * day)),
                      snapshot(claimWindowEnd: now), snapshot(claimWindowEnd: now.addingTimeInterval(day))] {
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

  // MARK: - New installs

  @Test func newInstallUnderLimitIsDormant() {
    let phase = TrialOfferManager.resolvePhase(snapshot(doodleCount: 6))
    #expect(phase == .dormant)
  }

  @Test func newInstallAtLimitGetsOffer() {
    let phase = TrialOfferManager.resolvePhase(snapshot(doodleCount: 7))
    #expect(phase == .offerAvailable)
  }

  @Test func newInstallPastLimitGetsOffer() {
    let phase = TrialOfferManager.resolvePhase(snapshot(doodleCount: 12))
    #expect(phase == .offerAvailable)
  }

  // MARK: - Legacy installs (winback)

  @Test func legacyInstallGetsWinbackOfferRegardlessOfCount() {
    let phase = TrialOfferManager.resolvePhase(
      snapshot(isLegacyInstall: true, doodleCount: 0, freeLimit: 30)
    )
    #expect(phase == .offerAvailable)
  }

  @Test func legacyInstallMidAutoTrialIsTrialActiveNotOffer() {
    let phase = TrialOfferManager.resolvePhase(
      snapshot(isLegacyInstall: true, legacyStart: now)
    )
    #expect(phase == .trialActive)
  }

  @Test func legacyInstallCanRunClaimedSecondTrial() {
    let phase = TrialOfferManager.resolvePhase(
      snapshot(isLegacyInstall: true, claimedTrialStart: now.addingTimeInterval(-2 * day))
    )
    #expect(phase == .trialActive)
  }

  // MARK: - Claim window

  @Test func openClaimWindowReportsEndDate() {
    let end = now.addingTimeInterval(2 * day)
    let phase = TrialOfferManager.resolvePhase(
      snapshot(claimWindowEnd: end, doodleCount: 7)
    )
    #expect(phase == .claimWindow(end: end))
  }

  @Test func lapsedClaimWindowIsOfferExpired() {
    let phase = TrialOfferManager.resolvePhase(
      snapshot(claimWindowEnd: now.addingTimeInterval(-1), doodleCount: 7)
    )
    #expect(phase == .postTrial(reason: .offerExpired))
  }

  @Test func claimedTrialOutranksLapsedClaimWindow() {
    // Claiming in the window's final minutes must not resurface as
    // "offer expired" once the window's end date passes.
    let phase = TrialOfferManager.resolvePhase(
      snapshot(
        claimedTrialStart: now.addingTimeInterval(-1 * day),
        claimWindowEnd: now.addingTimeInterval(-0.5 * day)
      )
    )
    #expect(phase == .trialActive)
  }

  // MARK: - Claimed trial lifecycle

  @Test func claimedTrialWithinSevenDaysIsActive() {
    let phase = TrialOfferManager.resolvePhase(
      snapshot(claimedTrialStart: now.addingTimeInterval(-6.9 * day))
    )
    #expect(phase == .trialActive)
  }

  @Test func claimedTrialAfterSevenDaysIsTrialEnded() {
    let phase = TrialOfferManager.resolvePhase(
      snapshot(claimedTrialStart: now.addingTimeInterval(-7.1 * day))
    )
    #expect(phase == .postTrial(reason: .trialEnded))
  }

  // MARK: - Subscribers

  @Test func subscriberIsConvertedRegardlessOfEverythingElse() {
    let phase = TrialOfferManager.resolvePhase(
      snapshot(
        isSubscribed: true,
        isLegacyInstall: true,
        claimedTrialStart: now.addingTimeInterval(-30 * day),
        claimWindowEnd: now.addingTimeInterval(-20 * day),
        doodleCount: 100
      )
    )
    #expect(phase == .converted)
  }

  // MARK: - Free limit grandfathering

  @Test func storedLimitAlwaysWins() {
    #expect(SubscriptionManager.resolveFreeJoodleLimit(storedLimit: 30, legacyGraceExists: false) == 30)
    #expect(SubscriptionManager.resolveFreeJoodleLimit(storedLimit: 7, legacyGraceExists: true) == 7)
  }

  @Test func unmigratedLegacyInstallDefaultsToThirty() {
    #expect(SubscriptionManager.resolveFreeJoodleLimit(storedLimit: 0, legacyGraceExists: true)
            == SubscriptionManager.legacyFreeJoodlesAllowed)
  }

  @Test func unmigratedFreshInstallDefaultsToSeven() {
    #expect(SubscriptionManager.resolveFreeJoodleLimit(storedLimit: 0, legacyGraceExists: false)
            == SubscriptionManager.baseFreeJoodlesAllowed)
  }

  @Test func freshInstallDoesNotRequireAnAccount() {
    #expect(TrialOfferManager.isFirstSessionInstall(local: [:], remote: [:]))
    #expect(!TrialOfferManager.isFirstSessionInstall(local: ["hasCompletedOnboarding": true], remote: [:]))
    #expect(!TrialOfferManager.isFirstSessionInstall(local: ["isRevisitFromSettings": true], remote: [:]))
  }

  @Test(arguments: [
    "conversion_funnel_version", "free_joodle_limit", "funnel_is_legacy_install",
    "grace_period_start_date", "claimed_trial_start_date", "trial_claim_window_end",
    "trial_offer_autopresented", "post_trial_sheet_shown", "subscriptionProductID", "subscriptionExpirationDate"
  ])
  func priorStateExcludesInstallFromNewFlow(key: String) {
    #expect(!TrialOfferManager.isFirstSessionInstall(local: [key: 1], remote: [:]))
    #expect(!TrialOfferManager.isFirstSessionInstall(local: [:], remote: [key: 1]))
  }

  @Test func invitationWaitsForActivationAndDoesNotConsumeLimitOffer() {
    #expect(TrialInvitation.automatic(phase: .dormant, activated: false, invited: false, limitShown: false) == nil)
    #expect(TrialInvitation.automatic(phase: .dormant, activated: true, invited: false, limitShown: false) == .calendar)
    #expect(TrialInvitation.automatic(phase: .dormant, activated: true, invited: true, limitShown: false) == nil)
    #expect(TrialInvitation.automatic(phase: .offerAvailable, activated: true, invited: true, limitShown: false) == .limit)
    #expect(TrialInvitation.automatic(phase: .offerAvailable, activated: true, invited: true, limitShown: true) == nil)
    #expect(TrialInvitation.automatic(phase: .dormant, activated: true, invited: false, limitShown: true) == nil)
  }

  @Test func earlyDismissalNeverStartsOrExtendsAClock() {
    for invitation in [TrialInvitation.calendar, .settings] {
      #expect(!invitation.startsCountdown(in: .dormant))
      #expect(!invitation.startsCountdown(in: .offerAvailable))
    }
    for invitation in [TrialInvitation.limit, .canvas, .banner] {
      #expect(invitation.startsCountdown(in: .offerAvailable))
      #expect(!invitation.startsCountdown(in: .claimWindow(end: now)))
      #expect(!invitation.startsCountdown(in: .converted))
      #expect(!invitation.startsCountdown(in: .trialActive))
    }
  }

  @MainActor @Test func exactTrialAndClaimDeadlines() {
    #expect(TrialOfferManager.claimWindowDuration == 72 * 3600)
    let start = now.addingTimeInterval(-7 * day)
    #expect(TrialOfferManager.resolvePhase(snapshot(claimedTrialStart: start.addingTimeInterval(1))) == .trialActive)
    #expect(TrialOfferManager.resolvePhase(snapshot(claimedTrialStart: start)) == .postTrial(reason: .trialEnded))
    #expect(TrialOfferManager.resolvePhase(snapshot(claimWindowEnd: now)) == .postTrial(reason: .offerExpired))
    #expect(TrialOfferManager.resolvePhase(snapshot(isSubscribed: true, claimedTrialStart: start)) == .converted)
  }

  @MainActor @Test func launchSlotIsExclusiveUntilDismissal() {
    let coordinator = LaunchModalCoordinator()
    let first = UUID(), second = UUID()
    #expect(coordinator.take(.changelog))
    #expect(!coordinator.take(.trialClaim(first)))
    coordinator.takeOverriding(.widgetPaywall)
    coordinator.release(.changelog)
    #expect(!coordinator.take(.postTrial(second)))
    coordinator.release(.widgetPaywall)
    #expect(coordinator.take(.trialClaim(first)))
    #expect(!coordinator.take(.trialClaim(first)))
    coordinator.release(.trialClaim(second))
    #expect(!coordinator.take(.trialClaim(second)))
    coordinator.release(.trialClaim(first))
    #expect(coordinator.take(.postTrial(second)))
  }

  @MainActor @Test func sampleTraceSavesEditableStrokesWithoutReplacingOriginal() async throws {
    let image = try #require(UIImage(named: "AutoTraceSample"))
    let schema = Schema([DayEntry.self])
    let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
    let container = try ModelContainer(for: schema, configurations: [config])
    let context = container.mainContext
    let original = Data("original".utf8)
    let date = CalendarDate.today()
    let entry = DayEntry(body: "", calendarDate: date, drawingData: original)
    context.insert(entry)
    try context.save()
    let slot = DayEntry.DrawingSlot(date: date, entry: entry, index: entry.doodleCount)
    let target = try #require(TrialTraceTarget(scene: UUID(), date: date, year: date.year, entry: entry))
    let prepared = await TrialTraceRequest.prepare(image: image, target: target, detail: .default)
    let request = try #require(prepared)
    #expect(request.target.matches(slot))
    #expect(!request.target.matches(DayEntry.DrawingSlot(date: date, entry: entry, index: 0)))
    let result = request.result
    try #require(!result.strokes.isEmpty)
    let bytes = try JSONEncoder().encode(result.strokes)
    var pending: TrialTraceRequest? = request
    for _ in 0...1 {
      #expect(TrialTraceRequest.consume(&pending, active: false, target: target, in: context) == nil)
      #expect(pending?.id == request.id)
      let opened = TrialTraceRequest.consume(&pending, active: true, target: target, in: context)
      #expect(opened?.id == request.id)
      #expect(pending == nil)
      pending = opened
    }
    let saved = try #require(try target.save(bytes, slot: slot, current: target, in: context))
    let restored = try JSONDecoder().decode([PathData].self, from: #require(saved.data))
    #expect(restored.count == result.strokes.count)
    #expect(entry.drawingData == original)
    let reader = ModelContext(container)
    let persisted = try #require(try DayEntry.records(on: date, in: reader).first)
    #expect(persisted.entryForSharingDoodle(at: 1).drawingData == bytes)
    let edited = try JSONEncoder().encode(restored + restored.prefix(1))
    #expect(try saved.save(edited, in: reader)?.data == edited)
    #expect(try DayEntry.records(on: date, in: ModelContext(container)).count == 1)
  }
}

@MainActor
extension TrialOfferFunnelTests {
  private func journal() throws -> ModelContext {
    let schema = Schema([DayEntry.self])
    let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
    return ModelContext(try ModelContainer(for: schema, configurations: [config]))
  }

  @Test func onlyThePresentedClaimCanStartTheClockOnDismissal() {
    let coordinator = LaunchModalCoordinator()
    let owner = UUID(), other = UUID()
    #expect(coordinator.take(.trialClaim(owner)))
    #expect(coordinator.dismissClaim(presenter: owner) == nil)
    #expect(coordinator.take(.trialClaim(owner)))
    #expect(!coordinator.registerClaim(.calendar, presenter: other))
    #expect(coordinator.registerClaim(.limit, presenter: owner))
    #expect(!coordinator.registerClaim(.limit, presenter: owner))
    #expect(coordinator.dismissClaim(presenter: other) == nil)
    #expect(coordinator.dismissClaim(presenter: owner) == nil)
    #expect(TrialOfferManager.manualInvitation(phase: .offerAvailable, activated: true) == .banner)
    #expect(TrialOfferManager.manualInvitation(phase: .dormant, activated: true) == .settings)
    #expect(coordinator.take(.trialClaim(owner)))
    #expect(coordinator.registerClaim(.banner, presenter: owner))
    coordinator.userDeclinedClaim(presenter: owner)
    #expect(coordinator.dismissClaim(presenter: owner)?.startsCountdown(in: .offerAvailable) == true)
    #expect(coordinator.dismissClaim(presenter: owner) == nil)
    #expect(coordinator.take(.trialClaim(other)))
    #expect(coordinator.registerClaim(.canvas, presenter: other))
    coordinator.userDeclinedClaim(presenter: other)
    coordinator.takeOverriding(.widgetPaywall)
    #expect(coordinator.dismissClaim(presenter: other) == nil)
    #expect(coordinator.owner == .widgetPaywall)
  }

  @Test func failedFirstSaveLeavesNoActivationOrPendingDrawingAndCanRetry() throws {
    let context = try journal()
    let date = CalendarDate.today()
    let data = Data("[]".utf8)
    #expect(throws: CocoaError.self) {
      try OnboardingViewModel.persistDrawing(data, context: context, date: date, premium: false, limit: 7) { _ in
        throw CocoaError(.fileWriteOutOfSpace)
      }
    }
    #expect(!context.hasChanges)
    #expect(try context.fetchCount(SubscriptionManager.drawnDays) == 0)
    let result = try OnboardingViewModel.persistDrawing(data, context: context, date: date, premium: false, limit: 7)
    #expect(result.firstDrawing == date)
    #expect(try context.fetchCount(SubscriptionManager.drawnDays) == 1)
    let retry = try OnboardingViewModel.persistDrawing(Data([9]), context: context, date: date, premium: true, limit: 7)
    #expect(retry.firstDrawing == nil)
    #expect(try context.fetch(SubscriptionManager.drawnDays).map(\.drawingData) == [data])
  }

  @Test(arguments: [true, false])
  func restoredTodayWinsEvenWhenOnboardingReadAnEmptyDay(paid: Bool) throws {
    let context = try journal()
    let date = CalendarDate.today()
    let note = DayEntry(body: "note", calendarDate: date)
    context.insert(note)
    try context.save()
    let sync = ModelContext(context.container)
    let restored = try #require(try DayEntry.records(on: date, in: sync).first)
    restored.drawingData = Data([1])
    try sync.save()
    let result = try OnboardingViewModel.persistDrawing(
      Data([2]), context: context, date: date, premium: paid, limit: 7)
    #expect(result.firstDrawing == nil)
    let days = try DayEntry.records(on: date, in: ModelContext(context.container))
    #expect(days.map(\.drawingData) == [Data([1])])
    #expect(days.first?.body == "note")
  }

  @Test(arguments: [7, 30])
  func dayQuotaAllowsAdditionalSlotsButNoNewOrLockedDay(limit: Int) throws {
    let context = try journal()
    for day in 1...limit {
      context.insert(DayEntry(body: "", calendarDate: CalendarDate(year: 2025, month: 1, day: day), drawingData: Data([1])))
    }
    try context.save()
    let next = CalendarDate(year: 2025, month: 2, day: 1)
    let result = try OnboardingViewModel.persistDrawing(
      Data([2]), context: context, date: next, premium: false, limit: limit)
    #expect(result.firstDrawing == nil)
    #expect(try DayEntry.records(on: next, in: context).isEmpty)
    let entitled = try #require(try context.fetch(SubscriptionManager.drawnDays).last)
    #expect(SubscriptionManager.isDrawnDay(entitled))
    #expect(entitled.canAddDoodle)
    let days = try context.fetch(SubscriptionManager.drawnDays)
    #expect(SubscriptionManager.canEditDay(entitled, in: days, limit: limit))
    for index in 1...2 {
      let slot = DayEntry.DrawingSlot(date: CalendarDate(year: 2025, month: 1, day: limit), entry: entitled, index: index)
      _ = try slot.save(Data([UInt8(index + 1)]), in: context)
    }
    #expect(entitled.doodleCount == 3)
    #expect(try context.fetchCount(SubscriptionManager.drawnDays) == limit)
    let locked = DayEntry(body: "", calendarDate: next, drawingData: Data([4]))
    context.insert(locked)
    try context.save()
    let overLimit = try context.fetch(SubscriptionManager.drawnDays)
    #expect(!SubscriptionManager.canEditDay(locked, in: overLimit, limit: limit))
    for revisit in [false, true] {
      _ = try OnboardingViewModel.persistDrawing(
        Data([5]), context: context, date: next, premium: false, limit: limit, revisit: revisit)
    }
    let restored = try DayEntry.records(on: next, in: ModelContext(context.container))
    #expect(restored.map(\.drawingData) == [Data([4])])
    #expect(restored.first?.entryForSharingDoodle(at: 0).drawingData == Data([4]))
  }

  @Test func traceTargetRequiresSameSceneDateAndAvailableSlotEvenAfterReload() throws {
    let context = try journal()
    let date = CalendarDate.today()
    let scene = UUID()
    let target = try #require(TrialTraceTarget(scene: scene, date: date, year: date.year, entry: nil))
    #expect(target.isAvailable(in: context))
    #expect(TrialTraceTarget(scene: scene, date: nil, year: date.year, entry: nil) == nil)
    #expect(TrialTraceTarget(scene: scene, date: date, year: date.year - 1, entry: nil) == nil)
    #expect(TrialTraceTarget(scene: UUID(), date: date, year: date.year, entry: nil) != target)
    let sync = ModelContext(context.container)
    let entry = DayEntry(body: "", calendarDate: date, drawingData: Data([1]))
    sync.insert(entry)
    try sync.save()
    #expect(!target.isAvailable(in: context))
    let slot = try #require(TrialTraceTarget(scene: scene, date: date, year: date.year, entry: entry))
    #expect(slot.index == 1 && slot.isAvailable(in: context))
    for index in 1...2 {
      _ = try DayEntry.DrawingSlot(date: date, entry: entry, index: index).save(Data([3]), in: sync)
      #expect(!slot.isAvailable(in: context))
    }
    #expect(TrialTraceTarget(scene: scene, date: date, year: date.year, entry: entry) == nil)
    #expect(try context.fetchCount(SubscriptionManager.drawnDays) == 1)
  }

  @Test func lateBuild267RestoreSuppressesNewInviteWithoutMovingDeadlines() throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    for remote: [String: Any] in [
      ["free_joodle_limit": 7], ["trial_offer_autopresented": true],
      ["claimed_trial_start_date": now], ["trial_claim_window_end": now],
      ["post_trial_sheet_shown": true]
    ] {
      #expect(!TrialOfferManager.isFirstSessionInstall(local: [:], remote: remote))
      defaults.set(true, forKey: TrialOfferManager.firstSessionKey)
      TrialOfferManager.reconcileCohort(defaults: defaults, remote: remote)
      #expect(!defaults.bool(forKey: TrialOfferManager.firstSessionKey))
    }
    TrialOfferManager.reconcileCohort(defaults: defaults, remote: ["trial_claim_window_end": now.addingTimeInterval(day)])
    #expect(defaults.object(forKey: "trial_claim_window_end") as? Date == now)
    #expect(defaults.bool(forKey: "trial_offer_autopresented"))
    #expect(defaults.bool(forKey: "post_trial_sheet_shown"))
  }

  @Test func trialWidgetDeadlineSurvivesEncodingAndLaterAccessWins() throws {
    let end = now.addingTimeInterval(day)
    let trial = WidgetHelper.subscriptionStatus(paid: false, lifetime: false, paidEnd: now, trialEnd: end, now: now)
    let data = try JSONEncoder().encode(trial)
    let decoded = try JSONDecoder().decode(WidgetSubscriptionStatus.self, from: data)
    #expect(decoded.hasPremiumAccess && decoded.expirationDate == end)
    #expect(String(decoding: data, as: UTF8.self).contains("isSubscribed"))
    #expect(WidgetHelper.subscriptionStatus(paid: true, lifetime: false, paidEnd: now, trialEnd: end, now: now).expirationDate == end)
    #expect(WidgetHelper.subscriptionStatus(paid: true, lifetime: true, paidEnd: now, trialEnd: end).expirationDate == .distantFuture)
    #expect(!WidgetHelper.subscriptionStatus(paid: false, lifetime: false, paidEnd: nil, trialEnd: nil).hasPremiumAccess)
  }

  @Test func completedTraceHasOneAccessContext() {
    #expect(TrialOfferManager.traceEvent(phase: .converted, claimed: true) == .paidAutoTraceCompleted)
    #expect(TrialOfferManager.traceEvent(phase: .trialActive, claimed: true) == .trialAutoTraceCompleted)
    #expect(TrialOfferManager.traceEvent(phase: .trialActive, claimed: false) == nil)
    #expect(TrialOfferManager.traceEvent(phase: .postTrial(reason: .trialEnded), claimed: true) == nil)
  }

  @Test func onlySalesAlertsOpeningThePaywallAreDeferred() {
    func alert(_ type: RemoteAlert.AnnouncementType, _ url: String) -> RemoteAlert {
      RemoteAlert(id: "1", title: "", message: "", primaryButton: .init(text: "", url: url), type: type)
    }
    let sale = alert(.promo, "joodle://paywall?source=alert")
    #expect(sale.opensProPaywall)
    #expect(RemoteAlertService.shouldDefer(sale, claim: now, paid: false, now: now))
    #expect(!RemoteAlertService.shouldDefer(sale, claim: now, paid: true, now: now))
    #expect(!RemoteAlertService.shouldDefer(sale, claim: nil, paid: false, now: now))
    #expect(!RemoteAlertService.shouldDefer(sale, claim: now.addingTimeInterval(-7 * day), paid: false, now: now))
    #expect(!alert(.promo, "https://example.org").opensProPaywall)
    #expect(!alert(.community, "joodle://paywall").opensProPaywall)
    #expect(!alert(.tips, "joodle://paywall").opensProPaywall)
  }

  @Test func lateHistoryOutranksThisInstallsActivationAndInvite() throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let flags = ["first_doodle_on_calendar": true, "first_calendar_invited": true]
    let cohort = TrialOfferManager.firstSessionKey
    for history: [String: Any] in [
      ["free_joodle_limit": 7], ["claimed_trial_start_date": now],
      ["trial_offer_autopresented": true], ["trial_claim_window_end": now], ["post_trial_sheet_shown": true]
    ] {
      defaults.removePersistentDomain(forName: suite)
      defaults.set(true, forKey: cohort)
      let merged = history.merging(flags) { original, _ in original }
      TrialOfferManager.reconcileCohort(defaults: defaults, remote: merged, now: now)
      #expect(!defaults.bool(forKey: cohort))
      TrialOfferManager.reconcileCohort(defaults: defaults, remote: flags, now: now)
      #expect(!defaults.bool(forKey: cohort))
      #expect(!TrialOfferManager.isFirstSessionInstall(local: [:], remote: merged))
    }
    defaults.removePersistentDomain(forName: suite)
    defaults.set(false, forKey: cohort)
    TrialOfferManager.reconcileCohort(defaults: defaults, remote: flags)
    #expect(!defaults.bool(forKey: cohort))
    let claim: [String: Any] = ["claimed_trial_start_date": now, "first_session_claim_date": now]
    let restored = claim.merging(flags) { value, _ in value }
    defaults.set(TrialOfferManager.isFirstSessionInstall(local: [:], remote: restored), forKey: cohort)
    TrialOfferManager.reconcileCohort(defaults: defaults, remote: restored, now: now)
    #expect(defaults.bool(forKey: cohort))
    #expect(defaults.bool(forKey: "first_calendar_invited"))
    let earlier = now.addingTimeInterval(-8 * day)
    TrialOfferManager.reconcileCohort(defaults: defaults, remote: ["claimed_trial_start_date": earlier], now: now)
    TrialOfferManager.reconcileCohort(defaults: defaults, remote: restored, now: now)
    #expect(defaults.object(forKey: "claimed_trial_start_date") as? Date == earlier)
    #expect(!defaults.bool(forKey: cohort))
  }

  @Test(arguments: [true, false])
  func oldPresentationFlagKeepsItsReasonAfterClaimRestore(active: Bool) throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let start = now.addingTimeInterval(active ? -day : -8 * day)
    let remote: [String: Any] = ["post_trial_sheet_shown": true, "claimed_trial_start_date": start,
                                 "trial_claim_window_end": start.addingTimeInterval(60)]
    TrialOfferManager.reconcileCohort(defaults: defaults, remote: remote, now: now)
    TrialOfferManager.reconcileCohort(defaults: defaults, remote: remote, now: now.addingTimeInterval(10 * day))
    #expect(defaults.bool(forKey: "offer_expired_sheet_shown") == active)
    #expect(defaults.bool(forKey: "trial_ended_sheet_shown") == !active)
  }

  @Test(arguments: [true, false])
  func competingThirdSlotOrReplacementNeverCreatesAnotherDay(replace: Bool) throws {
    let context = try journal()
    let date = CalendarDate.today()
    let entry = DayEntry(body: "", calendarDate: date, drawingData: Data([1]))
    context.insert(entry)
    try context.save()
    _ = try DayEntry.DrawingSlot(date: date, entry: entry, index: 1).save(Data([2]), in: context)
    let slot = DayEntry.DrawingSlot(date: date, entry: entry, index: 2)
    let target = try #require(TrialTraceTarget(scene: UUID(), date: date, year: date.year, entry: entry))
    let other = TrialTraceTarget(scene: UUID(), date: date, year: date.year, entry: entry)
    #expect(try target.save(Data([8]), slot: slot, current: other, in: context) == nil)
    let writer = ModelContext(context.container)
    let concurrent = try #require(try DayEntry.records(on: date, in: writer).first)
    if replace {
      writer.delete(concurrent)
      writer.insert(DayEntry(body: "", calendarDate: date, drawingData: Data([3])))
      try writer.save()
    } else {
      _ = try DayEntry.DrawingSlot(date: date, entry: concurrent, index: 2).save(Data([3]), in: writer)
    }
    var requested = CalendarNavigation(date: now.addingTimeInterval(-day))
    requested.didDismiss(for: requested.id)
    #expect(requested.destination(canvasOpen: true) == nil)
    let result = try target.save(Data([9]), slot: slot, current: target, in: context)
    #expect(result == nil)
    #expect(requested.destination(canvasOpen: result == nil) == nil)
    #expect(requested.destination(canvasOpen: false) == requested)
    let rows = try DayEntry.records(on: date, in: ModelContext(context.container))
    #expect(rows.count == 1)
    #expect(rows.first?.doodles.last?.drawingData == Data([3]))
  }

  @Test func switchingSourceOrCancellingRejectsThePriorPhoto() {
    var source = TrialTraceSource()
    let photo = source.id
    source.reset()
    #expect(!source.accepts(photo))
    let sample = source.id
    #expect(source.accepts(sample))
    source.reset()
    #expect(!source.accepts(sample))
    #expect(!source.accepts(photo))
  }

  @Test func paidVisitRequiresExpiryBeforeForegroundAndOnePresentation() {
    let coordinator = LaunchModalCoordinator()
    coordinator.beginVisit(at: now)
    let end = now.addingTimeInterval(1)
    #expect(!coordinator.canOfferPurchase(trialEnd: end))
    coordinator.beginVisit(at: end)
    #expect(coordinator.canOfferPurchase(trialEnd: end))
    coordinator.paidOfferDidAppear()
    #expect(!coordinator.canOfferPurchase(trialEnd: end))
    #expect(!coordinator.canOfferPurchase(trialEnd: nil))
    coordinator.beginVisit(at: end.addingTimeInterval(day))
    #expect(coordinator.canOfferPurchase(trialEnd: end))
    let context = PaywallContext.trialEnded(offerExpired: false)
    #expect(!LimitedTimeOfferManager.displaysPromotion(productID: JoodleProducts.lifetime, context: context, active: true))
    #expect(!LimitedTimeOfferManager.displaysPromotion(productID: JoodleProducts.lifetimePromo, context: context, active: false))
    #expect(LimitedTimeOfferManager.displaysPromotion(productID: JoodleProducts.lifetimePromo, context: context, active: true))
  }

  @Test(arguments: [true, false])
  func delayedPromotionCancelsStaleSlideAndOnlyBuysTheDisplayedSKU(sticker: Bool) async throws {
    let actions = PaywallActions()
    let configuration = sticker ? PaywallConfiguration(verifyStickerPurchase: { _ in .free }) : PaywallConfiguration()
    let full = JoodleProducts.lifetime
    let promo = JoodleProducts.lifetimePromo
    var calls: [String] = []
    actions.selectedProductID = full
    let stale = try #require(actions.reserveSlide(full))
    #expect(!LimitedTimeOfferManager.windowIsOpen(anchor: nil, now: now))
    await Task.yield()
    let active = LimitedTimeOfferManager.windowIsOpen(anchor: now, now: now)
    actions.promotionChanged(active: active)
    actions.displayLifetime(active ? promo : full)
    @MainActor func slide(_ request: UUID, _ product: String, active: Bool) async {
      await actions.purchase(configuration, request: request, productID: product, selection: {
        actions.selectedProductID.flatMap { PaywallActions.eligibleProductID($0, promoActive: active) }
      }, active: false) {
        if !sticker || actions.beginPurchase(request, productID: product, selection: actions.selectedProductID) {
          calls.append(product)
        }
        return false
      }
    }
    await slide(stale, full, active: true)
    #expect(calls.isEmpty)
    #expect(actions.selectedProductID == promo)
    let valid = try #require(actions.reserveSlide(promo))
    await slide(valid, promo, active: true)
    #expect(calls == [promo])
    let expired = try #require(actions.reserveSlide(promo))
    let expiredWindow = LimitedTimeOfferManager.windowIsOpen(anchor: now, now: now.addingTimeInterval(day))
    await slide(expired, promo, active: expiredWindow)
    #expect(calls == [promo])
    #expect(!actions.busy)
  }

  @Test func widgetTimelineLocksAtLastVerifiedDeadline() throws {
    struct Entry: PremiumWidgetEntry {
      var date: Date
      var hasPremiumAccess: Bool
    }
    let start = now.addingTimeInterval(-7 * day)
    #expect(GracePeriodManager.hasAccess(start: start, now: now.addingTimeInterval(-1)))
    #expect(!GracePeriodManager.hasAccess(start: start, now: now))
    let paidEnd = now.addingTimeInterval(2 * day)
    let fallback = StoreKitManager.verifiedExpiry(status: nil, entitlement: paidEnd)
    #expect(fallback == paidEnd)
    let entry = Entry(date: now, hasPremiumAccess: true)
    for end in [nil, now.addingTimeInterval(day), paidEnd, now.addingTimeInterval(3 * day)] {
      let status = WidgetHelper.subscriptionStatus(paid: true, lifetime: false, paidEnd: fallback, trialEnd: end, now: now)
      let entries = status.timeline(startingWith: entry)
      #expect(entries.map(\.hasPremiumAccess) == [true, false])
      #expect(entries.last?.date == max(end ?? now, paidEnd))
    }
    #expect(!WidgetSubscriptionStatus(hasPremiumAccess: true).allowsAccess(at: now))
    #expect(!WidgetHelper.subscriptionStatus(paid: true, lifetime: false, paidEnd: nil, trialEnd: nil, now: now).hasPremiumAccess)
    let lifetime = WidgetHelper.subscriptionStatus(paid: true, lifetime: true, paidEnd: nil, trialEnd: nil)
    #expect(lifetime.timeline(startingWith: entry).count == 1)
  }

  @Test func trialReminderRemovalRunsOffTheMainThread() async {
    let usedMainThread = await withCheckedContinuation { continuation in
      let delivery = TrialReminderDelivery { continuation.resume(returning: Thread.isMainThread) }
      delivery.cancel()
    }
    #expect(!usedMainThread)
  }

  @Test(arguments: [true, false])
  func splitCloudClaimWindowAndLimitRestoreWithoutLosingCohort(originFirst: Bool) throws {
    for (key, origin, value): (String, String, Any) in [
      ("claimed_trial_start_date", "first_session_claim_date", now),
      ("trial_claim_window_end", "first_session_window_end", now.addingTimeInterval(day)),
      ("trial_offer_autopresented", "first_session_limit_shown", true)
    ] {
      let suite = UUID().uuidString
      let defaults = try #require(UserDefaults(suiteName: suite))
      defer { defaults.removePersistentDomain(forName: suite) }
      let cohort = TrialOfferManager.firstSessionKey
      defaults.set(true, forKey: cohort)
      let first = originFirst ? origin : key
      let second = originFirst ? key : origin
      TrialOfferManager.reconcileCohort(defaults: defaults, remote: [first: value], now: now)
      #expect(defaults.bool(forKey: cohort) == originFirst)
      if let date = value as? Date {
        #expect(defaults.object(forKey: key) as? Date == date)
      } else {
        #expect(defaults.bool(forKey: key))
      }
      TrialOfferManager.reconcileCohort(defaults: defaults, remote: [second: value], now: now)
      #expect(defaults.bool(forKey: cohort))
      TrialOfferManager.reconcileCohort(defaults: defaults, remote: ["free_joodle_limit": 7], now: now)
      TrialOfferManager.reconcileCohort(defaults: defaults, remote: [key: value, origin: value], now: now)
      #expect(!defaults.bool(forKey: cohort))
    }
  }

  @Test(arguments: ["first_doodle_on_calendar", "first_calendar_invited"])
  func eitherHalfOfRestoredInvitationAllowsManualReentryOnly(first: String) throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    defaults.set(true, forKey: TrialOfferManager.firstSessionKey)
    TrialOfferManager.reconcileCohort(defaults: defaults, remote: [first: true])
    let activated = defaults.bool(forKey: "first_doodle_on_calendar")
    let invited = defaults.bool(forKey: "first_calendar_invited")
    #expect(TrialInvitation.automatic(phase: .dormant, activated: activated, invited: invited, limitShown: false) == nil)
    #expect(TrialOfferManager.manualInvitation(phase: .dormant, activated: activated) == .settings)
  }

  @Test(arguments: [true, false], [true, false])
  func splitLegacyPresentationFollowsRestoredClaim(claimFirst: Bool, active: Bool) throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let start = now.addingTimeInterval(active ? -day : -8 * day)
    let claim = ["claimed_trial_start_date": start]
    let window: [String: Any] = ["trial_claim_window_end": start.addingTimeInterval(120), "post_trial_sheet_shown": true]
    if claimFirst {
      TrialOfferManager.reconcileCohort(defaults: defaults, remote: claim, now: now)
      TrialOfferManager.reconcileCohort(defaults: defaults, remote: window, now: now)
    } else {
      TrialOfferManager.reconcileCohort(defaults: defaults, remote: window, now: now)
      #expect(TrialOfferManager.hasPresented(.offerExpired, defaults: defaults))
      TrialOfferManager.reconcileCohort(defaults: defaults, remote: claim, now: now)
    }
    TrialOfferManager.reconcileCohort(defaults: defaults, remote: window, now: now.addingTimeInterval(10 * day))
    #expect(TrialOfferManager.hasPresented(.trialEnded, defaults: defaults) == !active)
    #expect(TrialOfferManager.hasPresented(.offerExpired, defaults: defaults))
  }

  @Test func onlyVerifiedBillingGraceExtendsWidgetAccess() {
    let expired = now.addingTimeInterval(-day)
    let end = now.addingTimeInterval(day)
    for inGrace in [true, false] {
      let period = SubscriptionPeriod(transactionEnd: expired, inBillingGrace: inGrace, graceEnd: end)
      #expect(period.transactionEnd == expired)
      let paid = period.accessEnd
      let widget = WidgetHelper.subscriptionStatus(paid: true, lifetime: false, paidEnd: paid, trialEnd: nil, now: now)
      #expect(widget.allowsAccess(at: now) == inGrace)
      #expect(!widget.allowsAccess(at: end))
      #expect(widget.expirationDate == (inGrace ? end : nil))
    }
    #expect(SubscriptionPeriod(transactionEnd: expired, inBillingGrace: true, graceEnd: nil).accessEnd == expired)
  }

  @Test func billingGraceSurvivesRelaunchWithoutMovingRenewalDate() throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let expired = now.addingTimeInterval(-day)
    let graceEnd = now.addingTimeInterval(day)
    defaults.set(expired, forKey: "subscriptionExpirationDate")
    #expect(SubscriptionPeriod(defaults: defaults) == SubscriptionPeriod(transactionEnd: expired))
    SubscriptionPeriod(transactionEnd: expired, inBillingGrace: true, graceEnd: graceEnd).save(to: defaults)
    let restored = SubscriptionPeriod(defaults: defaults)
    #expect(restored.inBillingGrace)
    #expect(restored.accessEnd == graceEnd)
    #expect(restored.transactionEnd == expired)
    #expect(defaults.object(forKey: "subscriptionExpirationDate") as? Date == expired)
    SubscriptionPeriod(transactionEnd: now).save(to: defaults)
    #expect(!SubscriptionPeriod(defaults: defaults).inBillingGrace)
    #expect(SubscriptionPeriod(defaults: defaults).accessEnd == now)
    #expect(defaults.object(forKey: "subscriptionBillingGraceEnd") == nil)
  }

  @Test func createTodayDefersDateAndCanvasAsOneAndRejectsStaleDismissal() throws {
    ShortcutActionState.navigateAndOpenCanvas(date: now, center: NotificationCenter())
    defer { ShortcutActionState.pending = nil }
    var create = try #require(ShortcutActionState.pending)
    #expect(create.destination(canvasOpen: false) == nil)
    create.didDismiss(for: create.id)
    #expect(create.destination(canvasOpen: true) == nil)
    let ready = try #require(create.destination(canvasOpen: false))
    #expect(ready.opensCanvas)
    #expect(ready.date == now)
    for date in [now, now.addingTimeInterval(-day)] {
      var newer = CalendarNavigation(date: date)
      newer.didDismiss(for: create.id)
      #expect(newer.destination(canvasOpen: false) == nil)
      newer.didDismiss(for: newer.id)
      #expect(newer.destination(canvasOpen: true) == nil)
      let result = try #require(newer.destination(canvasOpen: false))
      #expect(!result.opensCanvas)
      #expect(result.date == date)
    }
  }

  @Test(arguments: [true, false])
  func localClaimWhileLimitWindowOriginIsPending(limitFirst: Bool) throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let end = now.addingTimeInterval(day)
    let cohort = TrialOfferManager.firstSessionKey
    let origin = TrialOfferManager.firstClaimKey
    defaults.set(true, forKey: cohort)
    let window: [String: Any] = ["trial_claim_window_end": end, "trial_offer_autopresented": true]
    TrialOfferManager.reconcileCohort(defaults: defaults, remote: window, now: now)
    #expect(!defaults.bool(forKey: cohort))
    #expect(!TrialOfferManager.recordClaimOrigin(now, defaults: defaults))
    defaults.set(now, forKey: "claimed_trial_start_date")
    let limit: [String: Any] = ["first_session_limit_shown": true]
    let clock: [String: Any] = ["first_session_window_end": end]
    TrialOfferManager.reconcileCohort(defaults: defaults, remote: limitFirst ? limit : clock, now: now)
    #expect(!defaults.bool(forKey: cohort))
    #expect(defaults.object(forKey: origin) == nil)
    #expect(!TrialOfferManager.canSuggestTrace(phase: .trialActive, defaults: defaults))
    TrialOfferManager.reconcileCohort(defaults: defaults, remote: limitFirst ? clock : limit, now: now)
    TrialOfferManager.reconcileCohort(defaults: defaults, remote: window, now: now)
    #expect(defaults.bool(forKey: cohort))
    #expect(defaults.object(forKey: origin) as? Date == now)
    #expect(TrialOfferManager.canSuggestTrace(phase: .trialActive, defaults: defaults))
    #expect(!TrialOfferManager.canSuggestTrace(phase: .postTrial(reason: .trialEnded), defaults: defaults))
    #expect(defaults.object(forKey: "trial_claim_window_end") as? Date == end)
  }

  @Test(arguments: [true, false])
  func pendingClaimCannotAttributeAnOlderClaimOrExcludedInstall(olderClaim: Bool) throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let end = now.addingTimeInterval(day)
    let cohort = TrialOfferManager.firstSessionKey
    defaults.set(true, forKey: cohort)
    TrialOfferManager.reconcileCohort(defaults: defaults, remote: ["trial_claim_window_end": end])
    #expect(!TrialOfferManager.recordClaimOrigin(now, defaults: defaults))
    defaults.set(now, forKey: "claimed_trial_start_date")
    let prior: [String: Any] = olderClaim ? ["claimed_trial_start_date": now.addingTimeInterval(-day)] : [cohort: false]
    TrialOfferManager.reconcileCohort(defaults: defaults, remote: prior)
    TrialOfferManager.reconcileCohort(defaults: defaults, remote: ["first_session_window_end": end])
    #expect(!defaults.bool(forKey: cohort))
    #expect(defaults.object(forKey: TrialOfferManager.firstClaimKey) == nil)
    #expect(!TrialOfferManager.canSuggestTrace(phase: .trialActive, defaults: defaults))
    #expect(defaults.object(forKey: "claimed_trial_start_date") as? Date == (olderClaim ? now.addingTimeInterval(-day) : now))
  }

  @Test(arguments: [5, 6])
  func earlierRestoredStartCancelsQueuedAndAuthorizingReminders(daysAgo: Int) async throws {
    let (removed, signal) = AsyncStream.makeStream(of: Bool.self)
    let delivery = TrialReminderDelivery { signal.yield(true) }
    let original = try #require(delivery.begin(start: now, now: now))
    #expect(original.fireDate == now.addingTimeInterval(5 * day))
    let restored = now.addingTimeInterval(-Double(daysAgo) * day)
    #expect(delivery.begin(start: restored, now: now) == nil)
    #expect(!delivery.submitIfCurrent(original.id) { Issue.record("A stale reminder was submitted") })
    var iterator = removed.makeAsyncIterator()
    #expect(await iterator.next() == true)
    delivery.didSubmit()
    #expect(await iterator.next() == true)
    signal.finish()
  }

  @Test func returningFromSettingsPreservesYesterdayForThePreparedTrace() async throws {
    let provider = AppDataProvider(selectedYear: Calendar.current.component(.year, from: now))
    let yesterday = now.addingTimeInterval(-day)
    provider.selectDate(yesterday)
    let scene = UUID()
    func selection() -> TrialTraceTarget? {
      TrialTraceTarget(scene: scene, date: provider.selectedDateItem.map { .from($0.date) },
                       year: provider.selectedYear, entry: nil)
    }
    let context = try journal()
    let target = try #require(selection())
    let sample = try #require(UIImage(named: "AutoTraceSample"))
    var pending = await TrialTraceRequest.prepare(image: sample, target: target, detail: .default)
    let row = provider.gridItemOnAppear(today: now, preparedTrace: pending)
    #expect(row?.id == provider.getItemId(for: yesterday))
    let request = try #require(TrialTraceRequest.consume(&pending, active: true, target: selection(), in: context))
    #expect(request.target.date == .from(yesterday))
    #expect(provider.gridItemOnAppear(today: now, preparedTrace: nil)?.id == provider.getItemId(for: now))
    pending = request
    _ = provider.gridItemOnAppear(today: now, preparedTrace: pending)
    #expect(TrialTraceRequest.consume(&pending, active: true, target: selection(), in: context) == nil)
  }

  @Test(arguments: [true, false], [true, false])
  func moveReselectionYieldsToQueuedAndCompletedNavigation(moved: Bool, opensCanvas: Bool) throws {
    let provider = AppDataProvider(selectedYear: Calendar.current.component(.year, from: now))
    let source = now.addingTimeInterval(-day)
    let target = now.addingTimeInterval(-2 * day)
    let fallback = moved ? target : source
    provider.selectDate(source)
    provider.clearSelection()
    var navigation = CalendarNavigation(date: now, opensCanvas: opensCanvas)
    #expect(provider.selectAfterMove(fallback, navigation: navigation, canvasOpen: false) == nil)
    navigation.didDismiss(for: navigation.id)
    #expect(provider.selectAfterMove(fallback, navigation: navigation, canvasOpen: false) == nil)
    #expect(provider.selectedDateItem == nil)
    let request = try #require(navigation.destination(canvasOpen: false))
    provider.selectDate(request.date)
    #expect(provider.selectAfterMove(fallback, navigation: nil, canvasOpen: request.opensCanvas) == nil)
    #expect(provider.selectedDateItem?.id == provider.getItemId(for: now))
    provider.clearSelection()
    #expect(provider.selectAfterMove(fallback, navigation: nil, canvasOpen: true) == nil)
    #expect(provider.selectAfterMove(fallback, navigation: nil, canvasOpen: false)?.id == provider.getItemId(for: fallback))
  }

  @Test(arguments: [true, false])
  func limitOriginConfirmsLocalDismissalAndOptionalClaim(claimBeforeOrigin: Bool) throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let cohort = TrialOfferManager.firstSessionKey
    defaults.set(true, forKey: cohort)
    TrialOfferManager.reconcileCohort(defaults: defaults, remote: ["trial_offer_autopresented": true], now: now)
    let owner = UUID()
    let coordinator = LaunchModalCoordinator()
    #expect(coordinator.take(.trialClaim(owner)))
    #expect(coordinator.registerClaim(.banner, presenter: owner))
    coordinator.userDeclinedClaim(presenter: owner)
    let offer = try #require(coordinator.dismissClaim(presenter: owner))
    #expect(offer.startsCountdown(in: .offerAvailable))
    let end = now.addingTimeInterval(TrialOfferManager.claimWindowDuration)
    #expect(!TrialOfferManager.recordClaimWindow(end, defaults: defaults))
    let claimed = now.addingTimeInterval(60)
    if claimBeforeOrigin {
      #expect(!TrialOfferManager.recordClaimOrigin(claimed, defaults: defaults))
      defaults.set(claimed, forKey: "claimed_trial_start_date")
    }
    TrialOfferManager.reconcileCohort(defaults: defaults, remote: ["trial_claim_window_end": end])
    #expect(!defaults.bool(forKey: cohort))
    #expect(defaults.object(forKey: "first_session_window_end") == nil)
    #expect(defaults.object(forKey: "trial_claim_window_end") as? Date == now.addingTimeInterval(72 * 3600))
    TrialOfferManager.reconcileCohort(defaults: defaults, remote: ["first_session_limit_shown": true])
    #expect(defaults.bool(forKey: cohort))
    #expect(defaults.object(forKey: "first_session_window_end") as? Date == end)
    #expect(defaults.object(forKey: "trial_claim_window_end") as? Date == end)
    #expect(TrialOfferManager.canSuggestTrace(phase: .trialActive, defaults: defaults) == claimBeforeOrigin)
  }

  @Test(arguments: [true, false])
  func earlierWindowOrExcludedInstallCannotInheritLocalWindowOrigin(earlier: Bool) throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let cohort = TrialOfferManager.firstSessionKey
    defaults.set(true, forKey: cohort)
    TrialOfferManager.reconcileCohort(defaults: defaults, remote: ["trial_offer_autopresented": true])
    let localEnd = now.addingTimeInterval(3 * day)
    #expect(!TrialOfferManager.recordClaimWindow(localEnd, defaults: defaults))
    let remote: [String: Any] = earlier ? ["trial_claim_window_end": now] : [cohort: false]
    TrialOfferManager.reconcileCohort(defaults: defaults, remote: remote)
    TrialOfferManager.reconcileCohort(defaults: defaults, remote: ["first_session_limit_shown": true])
    #expect(!defaults.bool(forKey: cohort))
    #expect(defaults.object(forKey: "trial_claim_window_end") as? Date == (earlier ? now : localEnd))
    #expect(defaults.object(forKey: "first_session_window_end") == nil)
  }
}
