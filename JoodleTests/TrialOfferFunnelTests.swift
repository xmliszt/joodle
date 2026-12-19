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
    legacyGraceActive: Bool = false,
    claimedTrialStart: Date? = nil,
    claimWindowEnd: Date? = nil,
    doodleCount: Int = 0,
    freeLimit: Int = 7
  ) -> TrialFunnelSnapshot {
    TrialFunnelSnapshot(
      isSubscribed: isSubscribed,
      isLegacyInstall: isLegacyInstall,
      legacyGraceActive: legacyGraceActive,
      claimedTrialStart: claimedTrialStart,
      claimWindowEnd: claimWindowEnd,
      doodleCount: doodleCount,
      freeLimit: freeLimit,
      now: now
    )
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
      snapshot(isLegacyInstall: true, legacyGraceActive: true)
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
    let saved = try #require(try slot.save(bytes, in: context))
    let restored = try JSONDecoder().decode([PathData].self, from: #require(saved.data))
    #expect(restored.count == result.strokes.count)
    #expect(entry.drawingData == original)
    #expect(entry.entryForSharingDoodle(at: 1).drawingData == bytes)
    let edited = try JSONEncoder().encode(restored + restored.prefix(1))
    #expect(try saved.save(edited, in: context)?.data == edited)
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
    #expect(coordinator.dismissClaim(presenter: owner)?.startsCountdown(in: .offerAvailable) == true)
    #expect(coordinator.dismissClaim(presenter: owner) == nil)
    #expect(coordinator.take(.trialClaim(other)))
    #expect(coordinator.registerClaim(.canvas, presenter: other))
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

  @Test func trialWidgetDeadlineSurvivesEncodingAndPaidAccessWins() throws {
    let end = now.addingTimeInterval(day)
    let trial = WidgetHelper.subscriptionStatus(paid: false, lifetime: false, paidEnd: now, trialEnd: end)
    let data = try JSONEncoder().encode(trial)
    let decoded = try JSONDecoder().decode(WidgetSubscriptionStatus.self, from: data)
    #expect(decoded.hasPremiumAccess && decoded.expirationDate == end)
    #expect(String(decoding: data, as: UTF8.self).contains("isSubscribed"))
    #expect(WidgetHelper.subscriptionStatus(paid: true, lifetime: false, paidEnd: now, trialEnd: end).expirationDate == now)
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
    #expect(alert(.promo, "joodle://paywall?source=alert").opensProPaywall)
    #expect(!alert(.promo, "https://example.org").opensProPaywall)
    #expect(!alert(.community, "joodle://paywall").opensProPaywall)
    #expect(!alert(.tips, "joodle://paywall").opensProPaywall)
  }
}
