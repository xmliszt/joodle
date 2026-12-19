//
//  StandalonePaywallView.swift
//  Joodle
//
//  Standalone paywall view presented as a bottom sheet
//

import SwiftUI
import StoreKit

struct StandalonePaywallView: View {
    let source: String
    var context: PaywallContext = .expired
    var verifyStickerPurchase: PaywallConfiguration.StickerVerification?

    static func stickerLimit(actions: PaywallActions) -> Self {
        Self(source: "sticker_limit", verifyStickerPurchase: { preferLifetime in
            await StickerPurchase.verify {
                await StickerPurchase.read(Transaction.currentEntitlements, preferLifetime: preferLifetime)
            }
        }, actions: actions)
    }

    @Environment(\.dismiss) private var dismiss
    @StateObject private var storeManager = StoreKitManager.shared
    @StateObject private var subscriptionManager = SubscriptionManager.shared
    @StateObject private var ltoManager = LimitedTimeOfferManager.shared
    @State var actions = PaywallActions()
    @State private var isCheckingSubscription = true

    private func complete() {
        if verifyStickerPurchase != nil {
            dismiss()
        } else {
            Self.refreshAndDismiss(
                review: .shared,
                refresh: { await subscriptionManager.updateSubscriptionStatus() },
                dismiss: { dismiss() }
            )
        }
    }

    @discardableResult
    static func refreshAndDismiss(
        review: ReviewRequestManager,
        refresh: @escaping @MainActor () async -> Void,
        dismiss: @escaping @MainActor () -> Void
    ) -> Task<Void, Never> {
        review.startStoreOperation {
            await refresh()
            dismiss()
        }
    }

    var body: some View {
        NavigationStack {
            ZStack {
                if isCheckingSubscription {
                    // Show loading while checking subscription status
                    ProgressView()
                        .scaleEffect(1.5)
                } else {
                    PaywallContentView(configuration: PaywallConfiguration(
                        context: context,
                        useOnboardingStyle: false,
                        paywallSource: source,
                        verifyStickerPurchase: verifyStickerPurchase,
                        onPurchaseComplete: complete,
                        onContinueFree: nil,
                        onRestoreComplete: complete
                    ), actions: actions)
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        if verifyStickerPurchase != nil { actions.dismiss() }
                        dismiss()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.appFont(size: 15, weight: .bold))
                            .foregroundColor(.secondary)
                    }
                }
            }
        }
        .presentationDragIndicator(.visible)
        // The paywall commits to a dark, premium look — the live feature demos
        // are designed against dark, and it reads as more premium than the
        // adaptive app chrome.
        .preferredColorScheme(.dark)
        .postHogScreenView("Paywall - Standalone")
        .onChange(of: ltoManager.isActive) { _, active in
            // The countdown hit zero under the open sheet — the offer is gone,
            // so the sheet goes with it. A purchase also flips isActive, but
            // that path dismisses via onPurchaseComplete after its own flow.
            if context == .limitedTimeOffer, !active, !subscriptionManager.isSubscribed {
                dismiss()
            }
        }
        .task {
            if verifyStickerPurchase == nil {
                await subscriptionManager.updateSubscriptionStatus()
            }

            // The pay screen is pointless for someone who already has premium — dismiss it.
            // The trial-status sheet is the exception: a trial user DOES have premium access
            // (via the grace period), and seeing their own trial status is the whole point.
            switch context {
            case .expired, .trialEnded:
                if verifyStickerPurchase == nil, subscriptionManager.hasPremiumAccess {
                    dismiss()
                    return
                }
            default:
                break
            }

            // The offer sheet stays for grace-period trial users — the trial
            // shouldn't block buying the discounted plan early. Only a real
            // purchase (subscription or lifetime) makes it pointless.
            if context == .limitedTimeOffer, subscriptionManager.isSubscribed {
                dismiss()
                return
            }

            isCheckingSubscription = false
            AnalyticsManager.shared.trackPaywallViewed(source: source)
        }
    }
}

#Preview {
    StandalonePaywallView(source: "preview")
}
