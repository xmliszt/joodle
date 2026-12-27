//
//  SensorBarBackdropTests.swift
//  JoodleTests
//

import SwiftData
import SwiftUI
import Testing
@testable import Joodle

@MainActor
struct SensorBarBackdropTests {
  nonisolated private static let bar = ScreenHardware.Duo.sensorBarWidth

  @Test(arguments: [HorizontalEdge.leading, .trailing])
  func blackCoversTheSensorBarAndNothingElse(edge: HorizontalEdge) async throws {
    let host = try HostedScreen(
      Color.white.ignoresSafeArea().blackSensorBar(), inNavigationStack: true,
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

  @Test func theBlackLeavesWithTheSensorBar() async throws {
    let host = try HostedScreen(
      Color.white.ignoresSafeArea().blackSensorBar(), inNavigationStack: true, right: Self.bar)
    defer { host.close() }
    let before = try await host.image()
    #expect(try before.pixel(atX: before.width - 2, y: 300) == [0, 0, 0, 255])
    host.setInsets(right: 0)
    let image = try await host.image()
    #expect(try image.pixel(atX: image.width - 2, y: 300) == [255, 255, 255, 255])
  }

  @Test func theBarsButtonsAreDarkOnlyWhileItIsThere() async throws {
    let host = try HostedScreen(Color.white.blackSensorBar(), inNavigationStack: true)
    defer { host.close() }
    try await host.settle()
    let buttons = host.addViewAboveNavigationBar(style: .light)
    host.setInsets(right: 40)
    try await host.settle()
    #expect(buttons.overrideUserInterfaceStyle == .light)
    host.setInsets(right: Self.bar)
    try await host.settle()
    #expect(buttons.overrideUserInterfaceStyle == .dark)
    host.setInsets(right: 0)
    try await host.settle()
    #expect(buttons.overrideUserInterfaceStyle == .unspecified)
    buttons.overrideUserInterfaceStyle = .light
    host.setInsets(right: 40)
    try await host.settle()
    #expect(buttons.overrideUserInterfaceStyle == .light)
  }

  @Test func theLeftAppInSplitViewHasItsBarOnAPageThatHidesTheNavigationBar() {
    let page = UIViewController()
    let navigationController = UINavigationController(rootViewController: page)
    navigationController.setNavigationBarHidden(true, animated: false)
    navigationController.view.frame = CGRect(x: 0, y: 0, width: 469, height: 669)
    let backdrop = SensorBarBackdrop(verticalBarEdge: { _ in .leading })
    backdrop.install(for: page)
    navigationController.view.layoutIfNeeded()
    #expect(backdrop.subviews.first?.frame == CGRect(x: 0, y: 0, width: Self.bar, height: 669))
  }

  @Test func aScreenWithoutANavigationStackHasNoBar() {
    let screen = UIViewController()
    let backdrop = SensorBarBackdrop()
    backdrop.install(for: screen)
    #expect(backdrop.superview == nil)
  }

  @Test(arguments: [
    (.duoCover, .dark, .light), (.duoInnerPortrait, .dark, .light), (.duoCover, .light, nil), (.iPhone17, .dark, nil),
  ] as [(LayoutFixture, ColorScheme, ColorScheme?)])
  func theStickerBookAsksForLightOnlyOnADarkDuo(
    fixture: LayoutFixture, colorScheme: ColorScheme, style: ColorScheme?
  ) async throws {
    var requested: ColorScheme?
    let host = try HostedScreen(
      StickerSettingsView()
        .onPreferenceChange(PreferredColorSchemeKey.self) { requested = $0 }
        .environment(\.layoutContext, fixture.context)
        .environment(\.colorScheme, colorScheme))
    defer { host.close() }
    try await host.settle()
    #expect(requested == style)
  }

  @Test func theStickerBookStaysLightOnceItsOwnStyleTurnsTheScreenLight() async throws {
    var requested: ColorScheme?
    let screen = ScreenStyle()
    let host = try HostedScreen(
      StyledScreen(style: screen) {
        StickerSettingsView().onPreferenceChange(PreferredColorSchemeKey.self) { requested = $0 }
      }
      .environment(\.layoutContext, LayoutFixture.duoCover.context))
    defer { host.close() }
    try await host.settle()
    screen.colorScheme = .light
    try await host.settle()
    #expect(requested == .light)
  }

  @Test func touchesPassThroughToTheContent() async throws {
    var tapped = false
    let host = try HostedScreen(
      Touchable { tapped = true }.ignoresSafeArea().blackSensorBar(),
      inNavigationStack: true, right: Self.bar)
    defer { host.close() }
    try await host.settle()
    host.touch(at: CGPoint(x: 100, y: 300))
    #expect(tapped)
  }

  @Test func aSideInsetNarrowerThanTheSensorBarStaysTheColorOfTheContent() async throws {
    let host = try HostedScreen(
      Color.white.ignoresSafeArea().blackSensorBar(), inNavigationStack: true, right: 40)
    defer { host.close() }
    let image = try await host.image()
    #expect(try image.pixel(atX: image.width - 2, y: 300) == [255, 255, 255, 255])
  }

  struct ToolbarCase: CustomTestStringConvertible {
    let testDescription: String
    let hasIcons: Bool
    let screen: @MainActor () -> any View
  }

  /// The system puts a toolbar's icon buttons in the bar and keeps its text buttons in the content.
  @Test(arguments: [
    ToolbarCase(testDescription: "calendar", hasIcons: true) {
      NavigationStack { ContentView(calendarNavigation: .constant(nil)) }
        .environment(\.layoutContext, LayoutFixture.duoCover.context)
        .environment(\.layoutSpec, .resolve(LayoutFixture.duoCover.context))
    },
    ToolbarCase(testDescription: "share", hasIcons: true) { ShareCardSelectorView(year: 2026) },
    ToolbarCase(testDescription: "paywall", hasIcons: true) { StandalonePaywallView(source: "test") },
    ToolbarCase(testDescription: "week picker", hasIcons: false) {
      WeekPickerSheet(year: 2026, startOfWeek: "monday", selectedWeekStart: .constant(.now)) {}
    },
    ToolbarCase(testDescription: "month picker", hasIcons: false) {
      MonthPickerSheet(year: 2026, selectedMonth: .constant(3)) {}
    },
    ToolbarCase(testDescription: "year picker", hasIcons: false) {
      YearPickerSheet(earliestYear: 2025, selectedYear: .constant(2026)) {}
    },
    ToolbarCase(testDescription: "alarm", hasIcons: false) { ReminderSheet(dateString: "2026-03-14") },
    ToolbarCase(testDescription: "plans", hasIcons: false) { ManagePlanSheet() },
    ToolbarCase(testDescription: "What's New", hasIcons: false) {
      WhatsNewSheet(entry: ChangelogEntry(version: "2.15", major: 2, minor: 15, date: .now, markdownContent: "New"))
    },
    ToolbarCase(testDescription: "onboarding", hasIcons: false) { OnboardingFlowView() },
  ])
  func theBarIsBlackOnlyWhereTheToolbarHasIcons(toolbar: ToolbarCase) async throws {
    let config = ModelConfiguration(isStoredInMemoryOnly: true, cloudKitDatabase: .none)
    let container = try ModelContainer(for: DayEntry.self, DayMood.self, configurations: config)
    let host = try HostedScreen(AnyView(toolbar.screen()).modelContainer(container))
    defer { host.close() }
    try await host.settle()
    let stack = try #require(host.navigationController)
    let items = try #require(stack.topViewController).navigationItem
    let groups = items.leadingItemGroups + items.centerItemGroups + items.trailingItemGroups
    let hasIcons = groups.flatMap(\.barButtonItems).contains { $0.image != nil }
    #expect(hasIcons == toolbar.hasIcons)
    #expect(stack.view.subviews.contains { $0 is SensorBarBackdrop } == hasIcons)
  }

  struct SheetCase: CustomTestStringConvertible {
    let testDescription: String
    var besideBar = false
    var presenter: ColorScheme = .light
    var asksFor: ColorScheme?
    let style: ColorScheme?
    let content: ColorScheme
    let contentBesideBar: ColorScheme?
  }

  @Test(arguments: [
    SheetCase(
      testDescription: "beside the bar", besideBar: true, style: .dark, content: .light, contentBesideBar: .light),
    SheetCase(
      testDescription: "beside the bar, over a dark screen", besideBar: true, presenter: .dark, style: .dark,
      content: .dark, contentBesideBar: .dark),
    SheetCase(
      testDescription: "beside the bar, content asks for dark", besideBar: true, asksFor: .dark, style: .dark,
      content: .dark, contentBesideBar: .dark),
    SheetCase(testDescription: "away from the bar", style: nil, content: .light, contentBesideBar: nil),
    SheetCase(
      testDescription: "away from the bar, content asks for dark", asksFor: .dark, style: .dark, content: .dark,
      contentBesideBar: nil),
  ])
  func aSheetTurnsDarkBesideTheBarWhileItsContentKeepsItsScheme(sheet: SheetCase) async throws {
    let recorder = SheetRecorder()
    let host = try HostedScreen(
      recorder.sheet(presenter: sheet.presenter, asksFor: sheet.asksFor),
      right: sheet.besideBar ? Self.bar : 0)
    defer { host.close() }
    try await host.settle()
    #expect(recorder.style == sheet.style)
    #expect(recorder.content == sheet.content)
    #expect(recorder.contentBesideBar == sheet.contentBesideBar)
  }

  @Test func aSheetThatLeavesTheBarReturnsToTheStyleOfItsContent() async throws {
    let recorder = SheetRecorder()
    let host = try HostedScreen(recorder.sheet(presenter: .light, asksFor: nil), right: Self.bar)
    defer { host.close() }
    try await host.settle()
    host.setInsets(right: 0)
    try await host.settle()
    #expect(recorder.style == .light)
    #expect(recorder.content == .light)
    #expect(recorder.contentBesideBar == nil)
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
    let host = try HostedScreen(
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

/// Records the style a sheet asks for and what its content sees.
@MainActor
private final class SheetRecorder {
  var style: ColorScheme?
  var content: ColorScheme?
  var contentBesideBar: ColorScheme?

  func sheet(presenter: ColorScheme, asksFor scheme: ColorScheme?) -> some View {
    Reader(recorder: self)
      .preferredColorScheme(scheme)
      .sheetBesideSensorBar(colorScheme: presenter)
      .onPreferenceChange(PreferredColorSchemeKey.self) { self.style = $0 }
  }

  private struct Reader: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.sheetContentColorScheme) private var sheetContentColorScheme
    let recorder: SheetRecorder

    var body: some View {
      Color.clear
        .onChange(of: colorScheme, initial: true) { recorder.content = colorScheme }
        .onChange(of: sheetContentColorScheme, initial: true) { recorder.contentBesideBar = sheetContentColorScheme }
    }
  }
}

@Observable
private final class ScreenStyle {
  var colorScheme = ColorScheme.dark
}

/// Show `content` in a style that a test can change while it is on screen.
private struct StyledScreen<Content: View>: View {
  let style: ScreenStyle
  @ViewBuilder let content: Content

  var body: some View { content.environment(\.colorScheme, style.colorScheme) }
}

/// A view that `HostedScreen.touch` finds by hit testing, then calls `action`.
private struct Touchable: UIViewRepresentable {
  let action: () -> Void

  func makeUIView(context: Context) -> Target { Target(action: action) }
  func updateUIView(_ target: Target, context: Context) {}

  final class Target: UIView {
    let action: () -> Void

    init(action: @escaping () -> Void) {
      self.action = action
      super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
  }
}

@MainActor
private final class FrameCounter: NSObject {
  private(set) var count = 0
  private var link: CADisplayLink?

  override init() {
    super.init()
    link = CADisplayLink(target: self, selector: #selector(countFrame))
    link?.add(to: .main, forMode: .common)
  }

  func stop() { link?.invalidate() }

  @objc private func countFrame() { count += 1 }
}

/// A view that fills a light window with extra safe area at its sides.
@MainActor
private final class HostedScreen {
  private let window: UIWindow

  init(_ content: some View, inNavigationStack: Bool = false, left: CGFloat = 0, right: CGFloat = 0) throws {
    let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
    window = UIWindow(windowScene: scene)
    window.overrideUserInterfaceStyle = .light
    let page = UIHostingController(rootView: content)
    window.rootViewController = inNavigationStack ? UINavigationController(rootViewController: page) : page
    setInsets(left: left, right: right)
    window.isHidden = false
  }

  func setInsets(left: CGFloat = 0, right: CGFloat = 0) {
    window.rootViewController?.additionalSafeAreaInsets = UIEdgeInsets(top: 0, left: left, bottom: 0, right: right)
  }

  /// Wait until the screen has been drawn a few times. A fixed time is not enough
  /// while other tests keep the main thread busy.
  func settle() async throws {
    let frames = FrameCounter()
    defer { frames.stop() }
    for _ in 0..<1000 where frames.count < 18 { try await Task.sleep(for: .milliseconds(20)) }
    try #require(frames.count >= 18)
  }

  func image() async throws -> CGImage {
    try await settle()
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    let image = UIGraphicsImageRenderer(size: window.bounds.size, format: format).image { _ in
      window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
    }
    return try #require(image.cgImage)
  }

  func addViewAboveNavigationBar(style: UIUserInterfaceStyle) -> UIView {
    let view = UIView()
    view.overrideUserInterfaceStyle = style
    window.rootViewController?.view.addSubview(view)
    return view
  }

  func touch(at point: CGPoint) {
    let hit = window.hitTest(point, with: nil)
    sequence(first: hit, next: { $0?.superview }).lazy.compactMap { $0 as? Touchable.Target }.first?.action()
  }

  var navigationController: UINavigationController? {
    func find(in controller: UIViewController) -> UINavigationController? {
      controller as? UINavigationController ?? controller.children.lazy.compactMap(find).first
    }
    return window.rootViewController.flatMap(find)
  }

  func close() { window.isHidden = true }
}
