//
//  TrialClaimPaywallView.swift
//  Joodle
//
import PhotosUI
import SwiftUI
import SwiftData

extension EnvironmentValues {
  @Entry var trialTraceTarget: TrialTraceTarget? = nil
  @Entry var trialTraceRequest: Binding<TrialTraceRequest?>? = nil
}

struct TrialTraceSource {
  private(set) var id = UUID()

  mutating func reset() { id = UUID() }

  func accepts(_ selection: UUID) -> Bool { id == selection }
}

struct TrialTraceRequest {
  let id = UUID()
  let target: TrialTraceTarget
  let result: AutoTraceResult

  static func consume(_ pending: inout Self?, active: Bool, target: TrialTraceTarget?, in context: ModelContext) -> Self? {
    guard active, let request = pending else { return nil }
    pending = nil
    guard request.target == target, request.target.isAvailable(in: context) else { return nil }
    return request
  }

  static func prepare(image: UIImage, target: TrialTraceTarget, detail: AutoTraceDetail) async -> Self? {
    let outcome = await AutoTraceEngine.trace(AutoTraceRequest(
      image: image, zoom: 1, rotation: .zero, offset: .zero, detail: detail))
    guard !Task.isCancelled, !outcome.strokes.isEmpty else { return nil }
    return Self(target: target, result: AutoTraceResult(strokes: outcome.strokes, detail: detail))
  }
}

struct TrialTraceTarget: Equatable {
  let scene: UUID
  let date: CalendarDate
  let entryID: PersistentIdentifier?
  let doodles: [UUID]
  var index: Int { doodles.count }

  init?(scene: UUID, date: CalendarDate?, year: Int, entry: DayEntry?) {
    guard let date, date.year == year, entry?.canAddDoodle != false,
          entry == nil || (entry?.dateString == date.dateString && entry?.isDeleted == false) else { return nil }
    self.scene = scene
    self.date = date
    entryID = entry?.persistentModelID
    doodles = entry?.doodles.map(\.id) ?? []
  }

  @MainActor
  func save(
    _ bytes: Data, slot: DayEntry.DrawingSlot, current: Self?, in context: ModelContext,
    commit: (ModelContext) throws -> Void = { try $0.save() }
  ) throws -> DayEntry.DrawingSlot? {
    guard self == current, matches(slot) else { return nil }
    if context.hasChanges { try commit(context) }
    let rows = try DayEntry.records(on: date, in: ModelContext(context.container))
    guard rows.count <= 1, self == Self(scene: scene, date: date, year: date.year, entry: rows.first) else { return nil }
    defer { if context.hasChanges { context.rollback() } }
    return try slot.save(bytes, in: context, requireEmptySlot: true, commit: commit)
  }

  func matches(_ slot: DayEntry.DrawingSlot) -> Bool {
    slot.date == date && slot.entryID == entryID && slot.index == index && slot.data == nil
  }

  func isAvailable(in context: ModelContext) -> Bool {
    guard let matches = try? DayEntry.records(on: date, in: ModelContext(context.container)),
          matches.count <= 1 else { return false }
    return self == Self(scene: scene, date: date, year: date.year, entry: matches.first)
  }
}

struct TrialClaimPaywallView: View {
  let invitation: TrialInvitation
  let presenter: UUID
  var canShow: () -> Bool = { true }
  @Environment(\.modelContext) private var modelContext
  @Environment(\.scenePhase) private var scenePhase
  @Environment(\.trialTraceTarget) private var target
  @Environment(\.trialTraceRequest) private var trialTraceRequest
  @State private var pickedTarget: TrialTraceTarget?
  @ObservedObject private var modals = LaunchModalCoordinator.shared
  @ObservedObject private var subscription = SubscriptionManager.shared
  @State private var presented = false
  @State private var buying = false
  @State private var choosingPhoto = false
  @State private var pickingPhoto = false
  @State private var source = TrialTraceSource()
  @State private var photo: PhotosPickerItem?
  @State private var photoFailed = false
  @State private var imageToTrace: UIImage?
  @State private var traceFailed = false

  @Environment(\.dismiss) private var dismiss
  @StateObject private var trialOfferManager = TrialOfferManager.shared
  @StateObject private var gracePeriodManager = GracePeriodManager.shared

  /// Flips the view from offer to celebration once the claim lands.
  @State private var claimed = false

  private var ownsSheet: Bool { modals.owner == .trialClaim(presenter) }

  private var validOffer: Bool {
    ownsSheet && trialOfferManager.canPresent(invitation) && !subscription.isSubscribed
  }

  var body: some View {
    ZStack {
      if claimed {
        celebration
          .transition(.opacity.combined(with: .scale(scale: 0.92)))
      } else {
        offer
          .transition(.opacity)
      }
    }
    .animation(.springFkingSatifying, value: claimed)
    .presentationDragIndicator(.visible)
    // Same committed dark, premium look as every other paywall surface.
    .preferredColorScheme(.dark)
    .modifier(CommerceReviewSuppression())
    .postHogScreenView("Trial Claim Paywall")
    .onAppear {
      guard !presented else { return }
      guard scenePhase == .active, validOffer, canShow(),
            modals.registerClaim(invitation, presenter: presenter) else {
        dismiss()
        return
      }
      presented = true
      trialOfferManager.markPresented(invitation)
    }
    .onDisappear {
      source.reset()
    }
    .onChange(of: ownsSheet) { _, owns in
      if !owns { dismiss() }
    }
    .onChange(of: validOffer) { _, valid in
      if !valid && !claimed && !buying {
        modals.invalidateClaim(presenter: presenter)
        dismiss()
      }
    }
    .onChange(of: target) { _, current in
      if current != pickedTarget {
        source.reset()
        pickedTarget = nil
        photo = nil
        imageToTrace = nil
        choosingPhoto = false
      }
    }
    .sheet(isPresented: $buying, onDismiss: {
      if !validOffer { dismiss() }
    }) {
      StandalonePaywallView(source: "early_invite_buy")
    }
    .confirmationDialog("Trace a photo into a doodle", isPresented: $choosingPhoto, titleVisibility: .visible) {
      Button("Photo library") { pickingPhoto = true }
      Button("Use sample photo") {
        source.reset()
        photo = nil
        trace(UIImage(named: "AutoTraceSample"))
      }
      Button("Cancel", role: .cancel) {}
    }
    .photosPicker(isPresented: $pickingPhoto, selection: $photo, matching: .images)
    .task(id: photo) {
      guard let photo else { return }
      let selection = source.id
      let data = try? await photo.loadTransferable(type: Data.self)
      let image = await ReferencePhotoImporter.squareReference(from: data)
      guard !Task.isCancelled, source.accepts(selection), self.photo == photo else { return }
      trace(image)
    }
    .task(id: imageToTrace) {
      guard let imageToTrace, let pickedTarget else { return }
      let selection = source.id
      let request = await TrialTraceRequest.prepare(
        image: imageToTrace, target: pickedTarget, detail: UserPreferences.shared.autoTraceDefaultDetail)
      guard !Task.isCancelled, source.accepts(selection), self.imageToTrace === imageToTrace else { return }
      self.imageToTrace = nil
      guard ownsSheet, claimed, self.pickedTarget == pickedTarget, target == pickedTarget,
            subscription.hasPremiumAccess, pickedTarget.isAvailable(in: modelContext) else {
        dismiss()
        return
      }
      guard let request else {
        traceFailed = true
        return
      }
      trialTraceRequest?.wrappedValue = request
      dismiss()
    }
    .alert("Nothing to Trace", isPresented: $traceFailed) {
      Button("OK") { photo = nil }
    }
    .alert("Unable to load photo", isPresented: $photoFailed) {
      Button("OK") { photo = nil }
    }
  }

  private func trace(_ image: UIImage?) {
    guard let pickedTarget, target == pickedTarget, ownsSheet, claimed,
          subscription.hasPremiumAccess, pickedTarget.isAvailable(in: modelContext) else {
      dismiss()
      return
    }
    guard let image else {
      photoFailed = true
      return
    }
    imageToTrace = image
  }

  // MARK: - Offer

  private var offerTitle: LocalizedStringResource {
    if invitation == .stickerPack { return "Try Joodle Pro free for 7 days" }
    return invitation.isEarly ? "Your 7 free days are waiting" : "Want to keep doodling?"
  }

  private var offerMessage: LocalizedStringResource {
    invitation == .stickerPack
      ? "Save unlimited stickers and unlock every Joodle Pro feature free for 7 days."
      : "The next 7 days of Joodle Pro are on us — unlimited doodles, every widget, everything."
  }

  private var offer: some View {
    VStack(spacing: 0) {
      ScrollView {
        VStack(spacing: 24) {
          GlossyCrownView(isSubscribed: true)
            .padding(.top, 36)

          VStack(spacing: 12) {
            Text(offerTitle)
              .font(.appFont(size: 34, weight: .bold))
              .multilineTextAlignment(.center)
              .fixedSize(horizontal: false, vertical: true)

            Text(offerMessage)
              .font(.appSubheadline())
              .foregroundColor(.secondary)
              .multilineTextAlignment(.center)
              .fixedSize(horizontal: false, vertical: true)
          }
          .padding(.horizontal, 28)

          // Countdown appears once the window is running (reopened from the
          // banner) — the urgency is real; claiming stops it for good.
          if case .claimWindow(let end) = trialOfferManager.phase {
            VStack(spacing: 10) {
              Text("Offer ends in")
                .font(.appCaption(weight: .medium))
                .foregroundColor(.secondary)
              CountdownTimerView(endDate: end, style: .pills)
            }
          }

          checklistCard
            .padding(.horizontal, 24)

          Text("This is not an App Store free trial. We simply switch Pro on for you. When it ends, you're back on Free automatically — nothing is charged.")
            .font(.appCaption())
            .foregroundColor(.secondary)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 32)
        }
        .frame(maxWidth: .infinity)
        .padding(.bottom, 24)
      }

      VStack(spacing: 12) {
        Button {
          claim()
        } label: {
          Text(invitation.isEarly ? "Start Free Trial" : "Claim my 7-day free trial")
            .font(.appHeadline())
            .foregroundColor(.appAccentContrast)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(
              Capsule().fill(
                LinearGradient(
                  colors: [.appAccent.opacity(0.75), .appAccent],
                  startPoint: .leading,
                  endPoint: .trailing
                )
              )
            )
        }

        if invitation.isEarly || invitation == .stickerPack {
          HStack {
            Button { buying = true } label: {
              Text("Buy Joodle Pro").frame(minHeight: 44)
            }
              .foregroundStyle(Color.appAccent)
            Spacer()
            Button(action: decline) {
              Text("Continue Free").frame(minHeight: 44)
            }
              .foregroundStyle(.primary)
          }
          .font(.appSubheadline(weight: .medium))
        } else {
          Button("Maybe later", action: decline)
            .font(.appSubheadline())
            .foregroundColor(.secondary)
            .padding(.vertical, 6)
        }
      }
      .padding(.horizontal, 24)
      .padding(.bottom, 16)
    }
  }

  private var checklistCard: some View {
    VStack(alignment: .leading, spacing: 14) {
      checklistRow("No credit card")
      checklistRow("No subscription started")
      checklistRow("Nothing to cancel")
    }
    .frame(maxWidth: .infinity, alignment: .leading)
    .padding(18)
    .background(
      RoundedRectangle(cornerRadius: 16, style: .continuous)
        .fill(Color.appAccent.opacity(0.10))
        .overlay(
          RoundedRectangle(cornerRadius: 16, style: .continuous)
            .strokeBorder(Color.appAccent.opacity(0.4), lineWidth: 1)
        )
    )
  }

  private func checklistRow(_ text: LocalizedStringResource) -> some View {
    HStack(spacing: 10) {
      Image(systemName: "checkmark.circle.fill")
        .font(.appFont(size: 18))
        .foregroundColor(.appAccent)
      Text(text)
        .font(.appBody(weight: .medium))
        .foregroundColor(.primary)
    }
  }

  // MARK: - Celebration

  private var celebration: some View {
    ProCelebrationView(
      message: "7 days of unlimited doodles, every widget, and many more exclusive features, start right now!",
      badge: gracePeriodManager.gracePeriodExpirationDate.map {
        Text("Pro until \($0, format: .dateTime.day().month())")
      },
      onTryAutoTrace: imageToTrace != nil || target == nil || trialTraceRequest == nil
        || !TrialOfferManager.canSuggestTrace(phase: trialOfferManager.phase, defaults: .standard)
        ? nil : {
          source.reset()
          photo = nil
          pickedTarget = target
          choosingPhoto = true
        },
      onContinue: {
        source.reset()
        pickedTarget = nil
        photo = nil
        imageToTrace = nil
        dismiss()
      }
    )
    .overlay(alignment: .top) {
      if imageToTrace != nil { ProgressView().padding() }
    }
  }

  private func decline() {
    guard presented, validOffer, scenePhase == .active else { return }
    modals.userDeclinedClaim(presenter: presenter)
    dismiss()
  }

  private func claim() {
    guard !claimed, presented, validOffer else { return }
    guard trialOfferManager.claimTrial(from: invitation) else {
      dismiss()
      return
    }
    Haptic.play(with: .medium)
    claimed = true
  }
}

#if DEBUG
#Preview("Offer") {
  TrialClaimPaywallView(invitation: .calendar, presenter: UUID())
}
#endif
