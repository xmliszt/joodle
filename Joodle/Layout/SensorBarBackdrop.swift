//
//  SensorBarBackdrop.swift
//  Joodle
//

import SwiftUI

extension View {
  /// Paint the Duo's sensor bar black behind its clock and buttons, so this
  /// screen's content ends where the bar begins. Applied to the root of a
  /// navigation stack, it covers every page of the stack.
  func blackSensorBar() -> some View {
    overlay {
      SensorBarBackdropInstaller()
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
  }

  /// Color the clock and this sheet's edge for the black sensor bar when the
  /// sheet reaches it. The system colors both by the sheet's style, so the
  /// sheet is dark there and its content keeps the scheme it asks for, or else
  /// `colorScheme`, the presenting view's.
  func sheetBesideSensorBar(colorScheme: ColorScheme) -> some View {
    modifier(SheetBesideSensorBarModifier(colorScheme: colorScheme))
  }

  /// Draw the toolbar buttons of a sheet in the dark style where they sit in
  /// the black sensor bar. Text items that stay horizontal turn dark too.
  func darkSheetSensorBarButtons() -> some View {
    modifier(DarkSheetSensorBarButtonsModifier())
  }

  /// Show this sheet in the style of the content under it, when that is in a
  /// sheet that is dark beside the sensor bar.
  func sheetKeepingContentColorScheme() -> some View {
    modifier(SheetKeepingContentColorSchemeModifier())
  }

  /// Keep this page's content from scrolling under the title beside the Duo's
  /// sensor bar. The system blurs the content there and colors the clock for
  /// that light blur, which makes it black on the black bar.
  func scrollsBelowTitleBesideSensorBar() -> some View {
    modifier(ScrollsBelowTitleModifier())
  }

  /// Keep this list's rows off the Duo's sensor bar. The system leaves no
  /// margin there, because it expects the page's background behind the bar.
  func sensorBarListMargin() -> some View {
    modifier(SensorBarListMarginModifier())
  }
}

private struct SheetBesideSensorBarModifier: ViewModifier {
  let colorScheme: ColorScheme
  @Environment(\.colorScheme) private var sheetColorScheme
  @State private var requestedColorScheme: ColorScheme?
  @State private var reachesBar = false
  /// If `true`, the sheet has reached the bar once and its style is set from
  /// then on. A sheet that was dark keeps that style until another one is set.
  @State private var setsColorScheme = false

  private var contentColorScheme: ColorScheme {
    setsColorScheme ? requestedColorScheme ?? colorScheme : sheetColorScheme
  }

  func body(content: Content) -> some View {
    content
      .onPreferenceChange(PreferredColorSchemeKey.self) { requestedColorScheme = $0 }
      .background {
        // Hides the sheet's own dark background.
        if reachesBar { Rectangle().fill(.background).ignoresSafeArea() }
      }
      .environment(\.colorScheme, contentColorScheme)
      .environment(\.sheetContentColorScheme, reachesBar ? contentColorScheme : nil)
      .transformPreference(PreferredColorSchemeKey.self) {
        if setsColorScheme { $0 = reachesBar ? .dark : contentColorScheme }
      }
      .onGeometryChange(for: Bool.self) { proxy in
        // A bar on the left, in Split View, has no clock to color.
        LayoutSpec.sensorBarInset(proxy.safeAreaInsets.trailing) > 0
      } action: {
        reachesBar = $0
        if $0 { setsColorScheme = true }
      }
  }
}

private struct DarkSheetSensorBarButtonsModifier: ViewModifier {
  @Environment(\.sheetContentColorScheme) private var sheetContentColorScheme

  func body(content: Content) -> some View {
    content.toolbarColorScheme(sheetContentColorScheme == nil ? nil : .dark, for: .navigationBar)
  }
}

private struct SheetKeepingContentColorSchemeModifier: ViewModifier {
  @Environment(\.sheetContentColorScheme) private var sheetContentColorScheme

  func body(content: Content) -> some View {
    content.preferredColorScheme(sheetContentColorScheme)
  }
}

private struct ScrollsBelowTitleModifier: ViewModifier {
  @Environment(\.layoutSpec) private var layoutSpec

  func body(content: Content) -> some View {
    // A scroll view runs under the title only from the edge of the safe area.
    content.padding(.top, layoutSpec.controlsInSensorBar ? 1 : 0)
  }
}

private struct SensorBarListMarginModifier: ViewModifier {
  @Environment(\.layoutSpec) private var layoutSpec

  func body(content: Content) -> some View {
    content
      .scrollsBelowTitleBesideSensorBar()
      .padding(layoutSpec.sensorBarEdge == .leading ? .leading : .trailing, layoutSpec.controlsInSensorBar ? 20 : 0)
      .background {
        if layoutSpec.controlsInSensorBar { Color(.systemGroupedBackground).ignoresSafeArea() }
      }
  }
}

private struct SensorBarBackdropInstaller: UIViewControllerRepresentable {
  func makeUIViewController(context: Context) -> Controller { Controller() }
  func updateUIViewController(_ controller: Controller, context: Context) {}

  final class Controller: UIViewController {
    private let backdrop = SensorBarBackdrop()

    override func viewIsAppearing(_ animated: Bool) {
      super.viewIsAppearing(animated)
      guard backdrop.superview == nil else { return }
      backdrop.install(for: self)
    }
  }
}

/// Fills its superview and draws only the part under the sensor bar.
final class SensorBarBackdrop: UIView {
  private let bar = UIView()
  private let verticalBarEdge: (UITraitCollection) -> HorizontalEdge?
  private var inNavigationStack = false
  private var stylesButtons = false

  private var navigationBarIndex: Int? {
    superview?.subviews.firstIndex { $0 is UINavigationBar }
  }

  init(verticalBarEdge: @escaping (UITraitCollection) -> HorizontalEdge? = ScreenHardware.verticalBarEdge(in:)) {
    self.verticalBarEdge = verticalBarEdge
    super.init(frame: .zero)
    isUserInteractionEnabled = false
    autoresizingMask = [.flexibleWidth, .flexibleHeight]
    bar.backgroundColor = .black
    addSubview(bar)
  }

  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  /// Add this view below the navigation bar of the controller's stack, or to the
  /// controller's own view when it is in none.
  func install(for controller: UIViewController) {
    inNavigationStack = controller.navigationController != nil
    let host: UIView = controller.navigationController?.view ?? controller.view
    frame = host.bounds
    if let navigationBar = controller.navigationController?.navigationBar {
      host.insertSubview(self, belowSubview: navigationBar)
    } else {
      host.addSubview(self)
    }
  }

  override func safeAreaInsetsDidChange() {
    super.safeAreaInsetsDidChange()
    setNeedsLayout()
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    // Reading the trait here also makes UIKit lay this view out when it changes.
    bar.frame = LayoutSpec.sensorBarFrame(
      in: bounds, safeArea: safeAreaInsets, verticalBarEdge: verticalBarEdge(traitCollection),
      inNavigationStack: inNavigationStack)
    styleButtons(besideBar: bar.frame.width > 0)
  }

  /// Draw the bar's buttons, which the system keeps in the views above the
  /// navigation bar, in the dark style.
  private func styleButtons(besideBar: Bool) {
    guard besideBar || stylesButtons, let siblings = superview?.subviews, let index = navigationBarIndex else { return }
    stylesButtons = besideBar
    for buttons in siblings[(index + 1)...] {
      buttons.overrideUserInterfaceStyle = besideBar ? .dark : .unspecified
    }
  }
}

extension EnvironmentValues {
  /// Color scheme of the content of a sheet that reaches the sensor bar; nil elsewhere.
  @Entry var sheetContentColorScheme: ColorScheme?
}
