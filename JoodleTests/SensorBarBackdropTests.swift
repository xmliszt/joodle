//
//  SensorBarBackdropTests.swift
//  JoodleTests
//

import SwiftUI
import Testing
@testable import Joodle

@MainActor
struct SensorBarBackdropTests {
  /// Width of the Duo's sensor bar.
  private static let bar: CGFloat = 84

  @Test(arguments: [HorizontalEdge.leading, .trailing])
  func blackCoversTheSensorBarAndNothingElse(edge: HorizontalEdge) async throws {
    let host = try HostedSheet(
      Color.white.ignoresSafeArea().blackSensorBar(),
      left: edge == .leading ? Self.bar : 0, right: edge == .trailing ? Self.bar : 0)
    defer { host.close() }
    let image = try await host.image()
    let bar = Int(Self.bar)
    let columns = edge == .leading
      ? (black: [1, bar - 2], white: [bar + 1, image.width - 2])
      : (black: [image.width - bar + 1, image.width - 2], white: [1, image.width - bar - 2])
    for x in columns.black { #expect(try image.pixel(atX: x, y: 300) == [0, 0, 0, 255], "column \(x)") }
    for x in columns.white { #expect(try image.pixel(atX: x, y: 300) == [255, 255, 255, 255], "column \(x)") }
  }

  @Test func aSideInsetNarrowerThanTheSensorBarStaysTheColorOfTheContent() async throws {
    let host = try HostedSheet(Color.white.ignoresSafeArea().blackSensorBar(), right: 40)
    defer { host.close() }
    let image = try await host.image()
    #expect(try image.pixel(atX: image.width - 2, y: 300) == [255, 255, 255, 255])
  }
}

/// A view that fills a light window with extra safe area at its sides.
@MainActor
private final class HostedSheet {
  private let window: UIWindow
  private let page: UIViewController

  init(_ content: some View, left: CGFloat = 0, right: CGFloat = 0) throws {
    let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
    window = UIWindow(windowScene: scene)
    page = UIHostingController(rootView: content)
    window.rootViewController = page
    setInsets(left: left, right: right)
    window.isHidden = false
  }

  func setInsets(left: CGFloat = 0, right: CGFloat = 0) {
    page.additionalSafeAreaInsets = UIEdgeInsets(top: 0, left: left, bottom: 0, right: right)
  }

  func settle() async throws { try await Task.sleep(for: .milliseconds(300)) }

  func image() async throws -> CGImage {
    try await settle()
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    let image = UIGraphicsImageRenderer(size: window.bounds.size, format: format).image { _ in
      window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
    }
    return try #require(image.cgImage)
  }

  func close() { window.isHidden = true }
}
