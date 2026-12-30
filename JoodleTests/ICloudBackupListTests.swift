import SwiftUI
import Testing
@testable import Joodle

@MainActor
struct ICloudBackupListTests {
  @Test func aRestoreShowsProgressAndClosesEveryWayBackUntilItEnds() async throws {
    let restore = Restore()
    let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
    let window = UIWindow(windowScene: scene)
    let host = UIHostingController(rootView: Page(restore: restore))
    window.rootViewController = host
    window.isHidden = false
    defer { window.isHidden = true }

    for isRunning in [false, true, false] {
      restore.isRunning = isRunning
      try await wait { shows(UIActivityIndicatorView.self, in: host.view) == isRunning }
      let stack = try #require(navigationController(in: host))
      try await wait { stack.viewControllers.count == 2 && stack.topViewController?.navigationItem.hidesBackButton == isRunning }
      let swipe = try #require(stack.interactivePopGestureRecognizer)
      #expect(swipe.delegate?.gestureRecognizerShouldBegin?(swipe) == !isRunning)
    }
  }

  /// Wait up to ten seconds for `condition`, then record an issue if it is still `false`.
  private func wait(for condition: () -> Bool) async throws {
    for _ in 0..<500 where !condition() { try await Task.sleep(for: .milliseconds(20)) }
    try #require(condition())
  }

  private func shows(_ type: UIView.Type, in view: UIView) -> Bool {
    view.isKind(of: type) || view.subviews.contains { shows(type, in: $0) }
  }

  private func navigationController(in controller: UIViewController) -> UINavigationController? {
    controller as? UINavigationController ?? controller.children.lazy.compactMap(navigationController).first
  }
}

@Observable
private final class Restore {
  var isRunning = false
}

/// The backup list where Settings opens it, one page above a page with the swipe back gesture.
private struct Page: View {
  @Bindable var restore: Restore

  var body: some View {
    NavigationStack(path: .constant([0])) {
      Color.clear
        .background(NavigationGestureEnabler())
        .navigationDestination(for: Int.self) { _ in ICloudBackupListView(isRestoring: $restore.isRunning) }
    }
  }
}
