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

  @Test func blackCoversTheBarWhenOnlyThePageOfANavigationStackHasTheInset() async throws {
    let host = try HostedSheet(
      Color.white.ignoresSafeArea().blackSensorBar(), inNavigationStack: true, left: Self.bar)
    defer { host.close() }
    let image = try await host.image()
    #expect(try image.pixel(atX: Int(Self.bar) - 2, y: 300) == [0, 0, 0, 255])
    #expect(try image.pixel(atX: Int(Self.bar) + 1, y: 300) == [255, 255, 255, 255])
  }

  @Test func aSideInsetNarrowerThanTheSensorBarStaysTheColorOfTheContent() async throws {
    let host = try HostedSheet(Color.white.ignoresSafeArea().blackSensorBar(), right: 40)
    defer { host.close() }
    let image = try await host.image()
    #expect(try image.pixel(atX: image.width - 2, y: 300) == [255, 255, 255, 255])
  }

  struct SheetCase: CustomTestStringConvertible {
    let testDescription: String
    var bar: CGFloat = SensorBarBackdropTests.bar
    var asksFor: ColorScheme?
    let sheet: ColorScheme?
    let content: ColorScheme
  }

  @Test(arguments: [
    SheetCase(testDescription: "beside the bar", sheet: .dark, content: .light),
    SheetCase(testDescription: "beside the bar, content asks for dark", asksFor: .dark, sheet: .dark, content: .dark),
    SheetCase(testDescription: "away from the bar", bar: 0, sheet: nil, content: .light),
    SheetCase(testDescription: "away from the bar, content asks for dark", bar: 0, asksFor: .dark, sheet: .dark, content: .dark),
  ])
  func aSheetIsDarkOnlyBesideTheBarAndItsContentKeepsItsScheme(sheet: SheetCase) async throws {
    let styles = SheetStyles()
    let host = try HostedSheet(styles.sheet(asksFor: sheet.asksFor), right: sheet.bar)
    defer { host.close() }
    try await host.settle()
    #expect(styles.sheet == sheet.sheet)
    #expect(styles.content == sheet.content)
  }

  @Test func aSheetThatLeavesTheBarReturnsToTheStyleOfItsContent() async throws {
    let styles = SheetStyles()
    let host = try HostedSheet(styles.sheet(asksFor: nil), right: Self.bar)
    defer { host.close() }
    try await host.settle()
    host.setInsets(right: 0)
    try await host.settle()
    #expect(styles.sheet == .light)
    #expect(styles.content == .light)
  }

  @Test(arguments: [
    (edge: nil, frame: CGRect(x: 0, y: 0, width: 300, height: 400)),
    (edge: .leading, frame: CGRect(x: 20, y: 1, width: 280, height: 399)),
    (edge: .trailing, frame: CGRect(x: 0, y: 1, width: 280, height: 399)),
  ] as [(edge: HorizontalEdge?, frame: CGRect)])
  func aListLeavesItsMarginOnTheSideOfTheBar(edge: HorizontalEdge?, frame: CGRect) async throws {
    var spec = LayoutSpec()
    spec.sensorBarEdge = edge
    var list = CGRect.zero
    let host = try HostedSheet(
      Color.clear
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("page")) } action: { list = $0 }
        .sensorBarListMargin()
        .environment(\.layoutSpec, spec)
        .frame(width: 300, height: 400)
        .coordinateSpace(name: "page"))
    defer { host.close() }
    try await host.settle()
    #expect(list == frame)
  }
}

/// Records the style a sheet asks for and the scheme its content sees.
@MainActor
private final class SheetStyles {
  var sheet: ColorScheme?
  var content: ColorScheme?

  func sheet(asksFor scheme: ColorScheme?) -> some View {
    ContentScheme { self.content = $0 }
      .preferredColorScheme(scheme)
      .sheetBesideSensorBar(colorScheme: .light)
      .onPreferenceChange(PreferredColorSchemeKey.self) { self.sheet = $0 }
  }

  private struct ContentScheme: View {
    @Environment(\.colorScheme) private var colorScheme
    let record: (ColorScheme) -> Void

    var body: some View {
      Color.clear.onChange(of: colorScheme, initial: true) { record(colorScheme) }
    }
  }
}

/// A view that fills a light window with extra safe area at its sides.
@MainActor
private final class HostedSheet {
  private let window: UIWindow
  private let page: UIViewController

  init(_ content: some View, inNavigationStack: Bool = false, left: CGFloat = 0, right: CGFloat = 0) throws {
    let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
    window = UIWindow(windowScene: scene)
    page = UIHostingController(rootView: content)
    window.rootViewController = inNavigationStack ? UINavigationController(rootViewController: page) : page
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
