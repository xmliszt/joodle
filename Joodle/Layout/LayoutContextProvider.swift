//
//  LayoutContextProvider.swift
//  Joodle
//

import SwiftUI

extension View {
  /// Measures the scene this view is given and publishes `layoutContext` and
  /// `layoutSpec` to the subtree. Applied once, at the window root. It observes
  /// the geometry rather than wrapping the content in a `GeometryReader`, so it
  /// changes nothing about how the root lays out.
  func layoutContextProvider() -> some View {
    modifier(LayoutContextProviderModifier())
  }
}

private struct LayoutContextProviderModifier: ViewModifier {
  @Environment(\.horizontalSizeClass) private var horizontalSizeClass
  @Environment(\.verticalSizeClass) private var verticalSizeClass

  /// Seeded from the key window so the very first frame already has real
  /// geometry; `onGeometryChange` takes over from there.
  @State private var probe = LayoutProbe.fromKeyWindow()
  @State private var hingePosture: DisplayHinge.Posture = .flat

  func body(content: Content) -> some View {
    let context = resolvedContext
    content
      .onGeometryChange(for: LayoutProbe.self) { proxy in
        let insets = proxy.safeAreaInsets
        return LayoutProbe(
          size: CGSize(
            width: proxy.size.width + insets.leading + insets.trailing,
            height: proxy.size.height + insets.top + insets.bottom),
          safeArea: insets
        )
      } action: { newProbe in
        // Zero shows up before the first layout and during scene teardown;
        // keep the last real measurement.
        guard newProbe.size.width > 0, newProbe.size.height > 0 else { return }
        // A change of class (fold, unfold, rotation into another class) is a
        // change of shape: animate every dependent layout on the new class's
        // transition spring. A same-class resize (a multitasking drag) just
        // tracks the finger. The fold also moves the scene to a screen with a
        // different orientation answer, so UIKit is asked again. The class
        // change is written on the next turn: written from inside this callback
        // mid-rotation, SwiftUI kept rendering the old value.
        let previousClass = LayoutClass(size: probe.size)
        let newContext = LayoutContext.resolve(
          probe: newProbe, hardware: .current(),
          horizontalSizeClass: horizontalSizeClass, verticalSizeClass: verticalSizeClass)
        if newContext.layoutClass != previousClass {
          DispatchQueue.main.async {
            withAnimation(spec(for: newContext).transitionAnimation) {
              probe = newProbe
            }
            LayoutOrientationPolicy.refresh()
          }
        } else {
          probe = newProbe
        }
#if DEBUG
        let insets = newProbe.safeArea
        print(
          "[Layout] scene \(Int(newProbe.size.width))×\(Int(newProbe.size.height))pt"
            + " safe(top \(Int(insets.top)) leading \(Int(insets.leading))"
            + " bottom \(Int(insets.bottom)) trailing \(Int(insets.trailing)))"
            + " class .\(LayoutClass(size: newProbe.size).rawValue)"
            + " model \(UIDevice.normalizedModelName)")
#endif
      }
      .observingHingePosture { newPosture in
        withAnimation(spec(for: context).transitionAnimation) {
          hingePosture = newPosture
        }
      }
      .environment(\.layoutContext, context)
      .environment(\.layoutSpec, spec(for: context))
  }

  /// In debug builds the Layout Lab's live overrides sit between the resolver
  /// and the views, so tuning the device in hand shows up immediately.
  private func spec(for context: LayoutContext) -> LayoutSpec {
    let resolved = LayoutSpec.resolve(context)
#if DEBUG
    return LayoutTuning.shared.apply(resolved, for: context.layoutClass)
#else
    return resolved
#endif
  }

  private var resolvedContext: LayoutContext {
    guard probe.size.width > 0, probe.size.height > 0 else { return .placeholder }
    return LayoutContext.resolve(
      probe: probe,
      hardware: .current(),
      horizontalSizeClass: horizontalSizeClass,
      verticalSizeClass: verticalSizeClass,
      hingePosture: hingePosture
    )
  }
}

private extension View {
  /// Call `action` with the posture of the device's hinge whenever it
  /// changes. Before iOS 27.1 no device reports one, so this returns the
  /// view unchanged.
  @ViewBuilder func observingHingePosture(_ action: @escaping (DisplayHinge.Posture) -> Void) -> some View {
    if #available(iOS 27.1, *) {
      onHingeChange { _, newContext in
        guard let hinge = newContext.hinge else { return }
        action(hinge.status == .partiallyOpen ? .folded : .flat)
      }
    } else {
      self
    }
  }
}

extension LayoutProbe {
  static func fromKeyWindow() -> LayoutProbe {
    guard let window = UIApplication.shared.connectedScenes
      .compactMap({ $0 as? UIWindowScene })
      .first?.windows.first
    else { return .zero }
    let insets = window.safeAreaInsets
    return LayoutProbe(
      size: window.bounds.size,
      safeArea: EdgeInsets(
        top: insets.top, leading: insets.left, bottom: insets.bottom, trailing: insets.right)
    )
  }
}
