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
    background(SensorBarBackdropInstaller())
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
  /// Stays `true` when an unfold takes the sheet off the bar. A sheet that was
  /// dark keeps that style until another one is set.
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
        LayoutSpec.sensorBarWidth(inset: max(proxy.safeAreaInsets.leading, proxy.safeAreaInsets.trailing)) > 0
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

    private var screen: UIViewController {
      sequence(first: self, next: \.parent).reduce(self) { $1 }
    }

    override func viewIsAppearing(_ animated: Bool) {
      super.viewIsAppearing(animated)
      view.isUserInteractionEnabled = false
      guard backdrop.superview == nil else { return }
      if let navigationController {
        backdrop.navigationController = navigationController
        backdrop.frame = navigationController.view.bounds
        navigationController.view.insertSubview(backdrop, belowSubview: navigationController.navigationBar)
      } else {
        backdrop.frame = screen.view.bounds
        screen.view.addSubview(backdrop)
      }
    }

    override func viewSafeAreaInsetsDidChange() {
      super.viewSafeAreaInsetsDidChange()
      backdrop.setNeedsLayout()
    }
  }
}

/// Fills its superview and draws only the part under the sensor bar, on the
/// side and at the width the safe area gives.
private final class SensorBarBackdrop: UIView {
  weak var navigationController: UINavigationController?
  private let bar = UIView()

  /// On the left in Split View only the pages of the navigation stack have the
  /// bar in their safe area.
  private var barInsets: (left: CGFloat, right: CGFloat) {
    let page = navigationController?.topViewController?.view.safeAreaInsets ?? .zero
    return (
      LayoutSpec.sensorBarWidth(inset: max(safeAreaInsets.left, page.left)),
      LayoutSpec.sensorBarWidth(inset: max(safeAreaInsets.right, page.right)))
  }

  init() {
    super.init(frame: .zero)
    isUserInteractionEnabled = false
    autoresizingMask = [.flexibleWidth, .flexibleHeight]
    bar.backgroundColor = .black
    addSubview(bar)
  }

  required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

  override func safeAreaInsetsDidChange() {
    super.safeAreaInsetsDidChange()
    setNeedsLayout()
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    let insets = barInsets
    bar.frame = insets.left > 0
      ? CGRect(x: 0, y: 0, width: insets.left, height: bounds.height)
      : CGRect(x: bounds.width - insets.right, y: 0, width: insets.right, height: bounds.height)
    styleButtons(besideBar: bar.frame.width > 0)
  }

  /// Draw the bar's buttons, which the system keeps in the views above the
  /// navigation bar, in the dark style.
  private func styleButtons(besideBar: Bool) {
    guard let siblings = superview?.subviews,
          let index = siblings.firstIndex(where: { $0 is UINavigationBar }) else { return }
    for buttons in siblings[(index + 1)...] {
      buttons.overrideUserInterfaceStyle = besideBar ? .dark : .unspecified
    }
  }
}

extension EnvironmentValues {
  /// Color scheme of the content of a sheet that reaches the sensor bar; nil elsewhere.
  @Entry var sheetContentColorScheme: ColorScheme?
}
