//
//  NavigationHelper.swift
//  Joodle
//
//  Created by Li Yuxuan on 2025.
//

import SwiftUI
import UIKit

struct CalendarNavigation: Equatable {
  let id = UUID()
  let date: Date
  var opensCanvas = false
  /// If `true`, the calendar changes to mood view and opens the day's mood picker.
  var opensMoodPicker = false
  private(set) var ready = false

  mutating func didDismiss(for request: UUID) {
    if id == request { ready = true }
  }

  /// Return this request once the calendar can follow it. One for the mood
  /// picker also waits for an open note, which loses its text when the day changes.
  func destination(canvasOpen: Bool, noteOpen: Bool = false) -> Self? {
    ready && !canvasOpen && !(noteOpen && opensMoodPicker) ? self : nil
  }

  /// Return the request of a `joodle://today` link. Its path `/mood` asks for the
  /// mood picker; any other path is ignored.
  static func today(link: URL) -> Self {
    CalendarNavigation(date: Date(), opensMoodPicker: link.path == "/mood")
  }
}

struct NavigationHelper {
  @MainActor
  static func navigate(_ request: CalendarNavigation, selection: Binding<CalendarNavigation?>) {
    ShortcutActionState.pending = nil
    SceneDelegate.pendingShortcutItem = nil
    // Leaving the restore would hide its result.
    guard !BackupActivity.shared.isRestoring else { return }
    selection.wrappedValue = request
    Haptic.play()
    dismissAllPresentedViews(animated: true) {
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
        selection.wrappedValue?.didDismiss(for: request.id)
      }
    }
  }

  /// Dismisses all presented view controllers (sheets, modals, navigation stacks)
  /// to return to the root ContentView with YearGridView
  /// - Parameters:
  ///   - animated: Whether to animate the dismissal
  ///   - completion: Closure called after all dismissals and navigation pops complete
  static func dismissAllPresentedViews(animated: Bool = true, completion: (() -> Void)? = nil) {
    guard let windowScene = UIApplication.shared.connectedScenes.first as? UIWindowScene,
          let rootViewController = windowScene.windows.first?.rootViewController else {
      completion?()
      return
    }

    // Find the topmost presented view controller and dismiss from root
    // This ensures all presented VCs are dismissed in one operation
    let topmost = findTopmostPresentedViewController(from: rootViewController)
    if topmost !== rootViewController {
      // Dismiss from root dismisses the entire presentation stack at once
      rootViewController.dismiss(animated: animated) {
        // After dismissal completes, pop navigation stacks
        popAllNavigationStacks(from: rootViewController)
        // Call completion after everything is done
        completion?()
      }
    } else {
      // No presented VCs, just pop navigation stacks
      popAllNavigationStacks(from: rootViewController)
      // Call completion
      completion?()
    }
  }

  /// Finds the topmost presented view controller in the hierarchy
  private static func findTopmostPresentedViewController(from viewController: UIViewController) -> UIViewController {
    if let presented = viewController.presentedViewController {
      return findTopmostPresentedViewController(from: presented)
    }
    return viewController
  }

  /// Pops all navigation controllers to root
  private static func popAllNavigationStacks(from viewController: UIViewController) {
    // Check if it's a navigation controller
    if let navController = viewController as? UINavigationController {
      if navController.viewControllers.count > 1 {
        navController.popToRootViewController(animated: false)
      }
    }

    // Check children recursively
    for child in viewController.children {
      popAllNavigationStacks(from: child)
    }
  }
}
