import StoreKit
import SwiftUI

@MainActor
final class CalendarReview: NSObject, UIGestureRecognizerDelegate {
  private let id = UUID()
  private let manager: ReviewRequestManager
  private weak var anchor: UIView?
  private var notePresented = false
  private lazy var interaction: UIGestureRecognizer = {
    let recognizer = UITapGestureRecognizer()
    recognizer.delegate = self
    return recognizer
  }()

  init(manager: ReviewRequestManager) {
    self.manager = manager
  }

  private var focused: Bool {
    guard let window = anchor?.window else { return false }
    return window.isKeyWindow && window.windowScene?.activationState == .foregroundActive
  }

  private var ready: Bool {
    focused && !notePresented && anchor?.window?.rootViewController?.presentedViewController == nil
      && LaunchModalCoordinator.shared.owner == nil && RemoteAlertService.shared.currentAlert == nil
  }

  func doodleSaved() {
    guard focused, let window = anchor?.window else { return }
    if manager.doodleSaved(in: id, onEnd: { [weak interaction] in
      if let interaction { interaction.view?.removeGestureRecognizer(interaction) }
    }) {
      window.addGestureRecognizer(interaction)
    }
  }

  func cancel() {
    manager.cancel(in: id)
  }

  func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive event: UIEvent) -> Bool {
    if !notePresented && (event.type == .touches || event.type == .presses || event.type == .scroll) {
      cancel()
    }
    return false
  }

  struct Observer: UIViewRepresentable {
    let review: CalendarReview

    func makeUIView(context: Context) -> UIView {
      let view = UIView()
      view.isUserInteractionEnabled = false
      review.anchor = view
      return view
    }

    func updateUIView(_ view: UIView, context: Context) {}
  }

  func noteChanged(presented: Bool, request: RequestReviewAction) {
    notePresented = presented
    if !presented { calendarReady(request: request) }
  }

  func lostFocus(_ notification: Notification) {
    if let window = notification.object as? UIWindow, window === anchor?.window {
      cancel()
    }
  }

  func calendarReady(request: RequestReviewAction) {
    guard !notePresented else { return }
    manager.calendarReady(in: id, stillReady: { [weak self] in self?.ready == true }) {
      request()
    }
  }
}

struct PaywallReviewSuppression: ViewModifier {
  @Environment(\.scenePhase) private var phase

  func body(content: Content) -> some View {
    content
      .onAppear { ReviewRequestManager.shared.suppressForSession() }
      .onChange(of: phase) {
        if phase == .active { ReviewRequestManager.shared.suppressForSession() }
      }
  }
}
