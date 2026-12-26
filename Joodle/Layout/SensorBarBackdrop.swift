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
        backdrop.frame = navigationController.view.bounds
        navigationController.view.insertSubview(backdrop, belowSubview: navigationController.navigationBar)
      } else {
        backdrop.frame = screen.view.bounds
        screen.view.addSubview(backdrop)
      }
    }
  }
}

/// Fills its superview and draws only the part under the sensor bar, on the
/// side and at the width the safe area gives.
private final class SensorBarBackdrop: UIView {
  private let bar = UIView()

  private var barInsets: (left: CGFloat, right: CGFloat) {
    (LayoutSpec.sensorBarWidth(inset: safeAreaInsets.left), LayoutSpec.sensorBarWidth(inset: safeAreaInsets.right))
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
