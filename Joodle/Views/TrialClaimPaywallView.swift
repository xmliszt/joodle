//
//  TrialClaimPaywallView.swift
//  Joodle
//
import PhotosUI
import SwiftUI

extension EnvironmentValues {
  @Entry var trialTracePhoto: Binding<UIImage?>? = nil
}

struct TrialClaimPaywallView: View {
  let invitation: TrialInvitation
  @Environment(\.trialTracePhoto) private var trialTracePhoto
  @ObservedObject private var subscription = SubscriptionManager.shared
  @State private var presented = false
  @State private var buying = false
  @State private var choosingPhoto = false
  @State private var pickingPhoto = false
  @State private var photo: PhotosPickerItem?
  @State private var photoFailed = false

  @Environment(\.dismiss) private var dismiss
  @StateObject private var trialOfferManager = TrialOfferManager.shared
  @StateObject private var gracePeriodManager = GracePeriodManager.shared

  /// Flips the view from offer to celebration once the claim lands.
  @State private var claimed = false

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
    .postHogScreenView("Trial Claim Paywall")
    .onAppear {
      guard !presented else { return }
      presented = true
      trialOfferManager.markPresented(invitation)
    }
    .onDisappear {
      if presented && !buying && !claimed {
        trialOfferManager.handleClaimSheetDismissed(invitation)
      }
    }
    .sheet(isPresented: $buying, onDismiss: {
      if subscription.isSubscribed { dismiss() }
    }) {
      StandalonePaywallView(source: "early_invite_buy")
    }
    .confirmationDialog("Trace a photo into a doodle", isPresented: $choosingPhoto, titleVisibility: .visible) {
      Button("Photo library") { pickingPhoto = true }
      Button("Use sample photo") { trace(UIImage(named: "AutoTraceSample")) }
      Button("Cancel", role: .cancel) {}
    }
    .photosPicker(isPresented: $pickingPhoto, selection: $photo, matching: .images)
    .task(id: photo) {
      guard let photo else { return }
      let data = try? await photo.loadTransferable(type: Data.self)
      let image = await ReferencePhotoImporter.squareReference(from: data)
      guard !Task.isCancelled else { return }
      trace(image)
    }
    .alert("Unable to load photo", isPresented: $photoFailed) {
      Button("OK") { photo = nil }
    }
  }

  private func trace(_ image: UIImage?) {
    guard let image else {
      photoFailed = true
      return
    }
    trialTracePhoto?.wrappedValue = image
    dismiss()
  }

  // MARK: - Offer

  private var offer: some View {
    VStack(spacing: 0) {
      ScrollView {
        VStack(spacing: 24) {
          GlossyCrownView(isSubscribed: true)
            .padding(.top, 36)

          VStack(spacing: 12) {
            Text(invitation.isEarly ? "Your 7 free days are waiting" : "Want to keep doodling?")
              .font(.appFont(size: 34, weight: .bold))
              .multilineTextAlignment(.center)
              .fixedSize(horizontal: false, vertical: true)

            Text("The next 7 days of Joodle Pro are on us — unlimited doodles, every widget, everything.")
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

        if invitation.isEarly {
          HStack {
            Button { buying = true } label: {
              Text("Buy Joodle Pro").frame(minHeight: 44)
            }
              .foregroundStyle(Color.appAccent)
            Spacer()
            Button { dismiss() } label: {
              Text("Continue Free").frame(minHeight: 44)
            }
              .foregroundStyle(.primary)
          }
          .font(.appSubheadline(weight: .medium))
        } else {
          Button("Maybe later") { dismiss() }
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
      onTryAutoTrace: trialTracePhoto == nil || !trialOfferManager.usesFirstSessionTrial
        ? nil : { choosingPhoto = true },
      onContinue: { dismiss() }
    )
  }

  private func claim() {
    guard !claimed else { return }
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
  TrialClaimPaywallView(invitation: .calendar)
}
#endif
