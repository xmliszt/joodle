//
//  WindowSnapshot.swift
//  JoodleTests
//

import SwiftUI
import Testing

/// A view on screen, so that glass, scroll views and tasks run as they do in the app.
@MainActor
final class HostedView {
  private let window: UIWindow
  private let size: CGSize

  init(_ content: some View, size: CGSize, style: UIUserInterfaceStyle = .light) throws {
    let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
    self.size = size
    window = UIWindow(windowScene: scene)
    window.overrideUserInterfaceStyle = style
    window.rootViewController = UIHostingController(
      rootView: content
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.white)
        .environment(\.colorScheme, style == .dark ? .dark : .light)
        .ignoresSafeArea())
    window.isHidden = false
    window.layoutIfNeeded()
  }

  /// Return the view as it looks now, at the requested pixels per point.
  func image(scale: CGFloat = 1) throws -> CGImage {
    let format = UIGraphicsImageRendererFormat()
    format.scale = scale
    let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
      window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
    }
    return try #require(image.cgImage)
  }

  func close() { window.isHidden = true }
}

/// Return a picture of a view once it has settled on screen.
@MainActor
func snapshot(of content: some View, size: CGSize) async throws -> CGImage {
  let host = try HostedView(content, size: size)
  defer { host.close() }
  try await Task.sleep(for: .milliseconds(300))
  return try host.image()
}
