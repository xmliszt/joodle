import SwiftData
import SwiftUI

struct OnboardingFlowView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @StateObject private var viewModel = OnboardingViewModel()

    var body: some View {
        NavigationStack(path: $viewModel.navigationPath) {
            // STARTING POINT
            stepView(rootStep)
                .blackSensorBar()
                .navigationDestination(for: OnboardingStep.self) { step in
                    stepView(step)
                }
        }
        .tint(.primary) // Sets the back button color globally
        .onChange(of: ObjectIdentifier(modelContext), initial: true) { _, _ in
            viewModel.modelContext = modelContext
        }
        .onChange(of: viewModel.shouldDismiss) { _, shouldDismiss in
            if shouldDismiss {
                dismiss()
            }
        }
        .postHogScreenView("Onboarding")
    }

    /// The first step shown: the drawing entry, or in debug builds the step
    /// whose index `JOODLE_ONBOARDING_STEP` names in the launch environment.
    private var rootStep: OnboardingStep {
#if DEBUG
        if let value = ProcessInfo.processInfo.environment["JOODLE_ONBOARDING_STEP"],
           let index = Int(value), OnboardingStep.allCases.indices.contains(index) {
            return OnboardingStep.allCases[index]
        }
#endif
        return .drawingEntry
    }

    @ViewBuilder
    private func stepView(_ step: OnboardingStep) -> some View {
        switch step {
        case .drawingEntry:
            DrawingEntryView(viewModel: viewModel)
        case .valueProposition:
            ValuePropView(viewModel: viewModel)
        case .yearGridDemo:
            InteractiveTutorialView(viewModel: viewModel)
        case .handednessSetup:
            HandednessSetupView(viewModel: viewModel)
        case .featureIntroWidgets:
            FeatureIntroWidgetsView(viewModel: viewModel)
        case .icloudConfig:
            iCloudConfigView(viewModel: viewModel)
        case .dailyReminder:
            DailyReminderConfigView(viewModel: viewModel)
        case .proPaywall:
            ProPaywallStepView(viewModel: viewModel)
        case .onboardingCompletion:
            OnboardingCompletionView(viewModel: viewModel)
        }
    }
}

// MARK: - Pro Paywall Step

struct ProPaywallStepView: View {
    @ObservedObject private var grace = GracePeriodManager.shared
    @ObservedObject private var funnel = TrialOfferManager.shared
    @ObservedObject var viewModel: OnboardingViewModel

    var body: some View {
        PaywallContentView(configuration: PaywallConfiguration(
            context: .onboarding,
            useOnboardingStyle: true,
            paywallSource: "onboarding_paywall",
            onPurchaseComplete: {
                AnalyticsManager.shared.trackPaywallDismissed(source: "onboarding_paywall", didPurchase: true)
                viewModel.completeStep(.proPaywall)
            },
            onContinueFree: {
                AnalyticsManager.shared.trackPaywallDismissed(source: "onboarding_paywall", didPurchase: false)
                viewModel.completeStep(.proPaywall)
            }
        ))
        // The content forces its own dark scheme; this carries it out to the
        // window chrome so the status bar isn't left drawing dark glyphs on the
        // black background this step now has.
        .forcedWindowColorScheme(.dark)
        .onChange(of: grace.isInGracePeriod || (!funnel.shouldOfferPurchaseDuringSetup && funnel.phase != .converted), initial: true) { _, skip in
            if skip { viewModel.completeStep(.proPaywall) }
        }
        .postHogScreenView("Onboarding Paywall")
        .onAppear {
            AnalyticsManager.shared.trackPaywallViewed(source: "onboarding_paywall")
        }
    }
}
