import SwiftUI
import Testing
@testable import Joodle

@MainActor
struct BackupSettingsTests {
  @Test func aRestoreShowsProgressAndHidesTheWayBackUntilItEnds() async throws {
    let restore = Restore()
    let (window, host) = try show(BackupListPage(restore: restore))
    defer { window.isHidden = true }

    try await wait { navigationController(in: host)?.interactivePopGestureRecognizer?.delegate is NavigationGestureEnabler.Coordinator }
    let stack = try #require(navigationController(in: host))
    let swipe = try #require(stack.interactivePopGestureRecognizer)
    restore.path = [0]
    for isRunning in [true, false, true, false] {
      restore.isRunning = isRunning
      try await wait { shows(UIActivityIndicatorView.self, in: host.view) == isRunning }
      try await wait { stack.viewControllers.count == 2 && stack.topViewController?.navigationItem.hidesBackButton == isRunning }
      #expect(swipe.delegate?.gestureRecognizerShouldBegin?(swipe) == !isRunning)
    }
  }

  @Test func aManualBackupKeepsItsSpinnerAndItsResultWhenItsPageIsOpenedAgain() async throws {
    let backup = ManualBackup.shared
    backup.isRunning = true
    let (window, host) = try show(NavigationStack { BackupRestoreSettingsView() })
    defer {
      window.isHidden = true
      backup.isRunning = false
      backup.message = nil
    }
    try await wait { shows(UIActivityIndicatorView.self, in: host.view) }
    backup.isRunning = false
    try await wait { !shows(UIActivityIndicatorView.self, in: host.view) }
    window.isHidden = true

    backup.message = "Saved while the page was closed"
    let (reopened, page) = try show(NavigationStack { BackupRestoreSettingsView() })
    defer { reopened.isHidden = true }
    try await wait { (page.presentedViewController as? UIAlertController)?.message == backup.message }
  }

  @Test(arguments: [0, 2], [0, 2])
  func theRestoreQuestionSaysOnceThatAllEntriesAreReplaced(missing: Int, inCloud: Int) {
    let message = ICloudBackupListView.restoreMessage(missingPhotoCount: missing, cloudPhotoCount: inCloud, date: "June 1")
    #expect(message.components(separatedBy: "permanently replace all current entries").count == 2)
    #expect(message.contains("2 photos are missing") == (missing > 0))
    #expect(message.contains("2 photos are still in iCloud") == (inCloud > 0))
  }

  private func show(_ content: some View) throws -> (UIWindow, UIViewController) {
    let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
    let window = UIWindow(windowScene: scene)
    window.rootViewController = UIHostingController(rootView: content)
    window.isHidden = false
    return (window, try #require(window.rootViewController))
  }

  /// Wait up to ten seconds for `condition`, then record an issue if it is still `false`.
  private func wait(for condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
    for _ in 0..<500 where !condition() { try await Task.sleep(for: .milliseconds(20)) }
    try #require(condition(), sourceLocation: sourceLocation)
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
  var path: [Int] = []
}

/// The backup list where Settings opens it, one page above a page with the swipe back gesture.
private struct BackupListPage: View {
  @Bindable var restore: Restore

  var body: some View {
    NavigationStack(path: $restore.path) {
      Color.clear
        .background(NavigationGestureEnabler())
        .navigationDestination(for: Int.self) { _ in ICloudBackupListView(isRestoring: $restore.isRunning) }
    }
  }
}
