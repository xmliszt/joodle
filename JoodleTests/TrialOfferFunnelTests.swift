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
    #expect(coordinator.take(.changelog))
    #expect(!coordinator.take(.trialClaim))
    coordinator.takeOverriding(.widgetPaywall)
    coordinator.release(.changelog)
    #expect(!coordinator.take(.postTrial))
    coordinator.release(.widgetPaywall)
    #expect(coordinator.take(.trialClaim))
    #expect(!coordinator.take(.trialClaim))
    coordinator.release(.trialClaim)
    #expect(coordinator.take(.postTrial))
  }

  @MainActor @Test func sampleTraceSavesEditableStrokesWithoutReplacingOriginal() async throws {
    let image = try #require(UIImage(named: "AutoTraceSample"))
    let result = await AutoTraceEngine.trace(AutoTraceRequest(
      image: image, zoom: 1, rotation: .zero, offset: .zero, detail: .default))
    try #require(!result.strokes.isEmpty)
    let bytes = try JSONEncoder().encode(result.strokes)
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
    let saved = try #require(try slot.save(bytes, in: context))
    let restored = try JSONDecoder().decode([PathData].self, from: #require(saved.data))
    #expect(restored.count == result.strokes.count)
    #expect(entry.drawingData == original)
    #expect(entry.entryForSharingDoodle(at: 1).drawingData == bytes)
    let edited = try JSONEncoder().encode(restored + restored.prefix(1))
    #expect(try saved.save(edited, in: context)?.data == edited)
  }
}
