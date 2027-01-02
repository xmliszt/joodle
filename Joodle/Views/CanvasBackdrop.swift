import SwiftUI

struct CanvasBackdrop: UIViewRepresentable {
  let onTap: (() -> Void)?

  func makeUIView(context: Context) -> BackdropView {
    let view = BackdropView()
    view.installTap(UITapGestureRecognizer())
    return view
  }

  func updateUIView(_ view: BackdropView, context: Context) {
    view.onTap = onTap
  }

  final class BackdropView: UIView, UIGestureRecognizerDelegate {
    var onTap: (() -> Void)?

    func installTap(_ tap: UITapGestureRecognizer) {
      tap.addTarget(self, action: #selector(dismiss))
      tap.delegate = self
      addGestureRecognizer(tap)
    }

    func gestureRecognizer(
      _ gestureRecognizer: UIGestureRecognizer,
      shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer
    ) -> Bool {
      other is ImmediateEdgePanRecognizer
    }

    @objc private func dismiss() {
      onTap?()
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive event: UIEvent) -> Bool {
      // The recognizer sees only the backdrop. The event includes fingers on the canvas and controls.
      let touches = event.allTouches ?? []
      return CanvasBackdrop.acceptsTap(
        touchCount: touches.count, at: touches.first?.location(in: window) ?? .zero,
        bubble: FeatureTipManager.shared.bubbleFrame)
    }
  }

  static func acceptsTap(touchCount: Int, at point: CGPoint, bubble: CGRect) -> Bool {
    touchCount == 1 && !bubble.contains(point)
  }
}
