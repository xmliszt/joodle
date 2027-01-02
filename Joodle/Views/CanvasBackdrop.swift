import SwiftUI

struct CanvasBackdrop: UIViewRepresentable {
  let onTap: (() -> Void)?

  func makeUIView(context: Context) -> BackdropView {
    let view = BackdropView()
    view.installTap(BackdropTap())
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
  }

  class BackdropTap: UITapGestureRecognizer {
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
      // The event includes fingers on the canvas and controls as well as the tap.
      guard CanvasBackdrop.acceptsTap(
        touchCount: event.allTouches?.count ?? 0, at: touches.first?.location(in: nil) ?? .zero,
        bubble: FeatureTipManager.shared.bubbleFrame
      ) else {
        state = .failed
        return
      }
      super.touchesBegan(touches, with: event)
    }
  }

  static func acceptsTap(touchCount: Int, at point: CGPoint, bubble: CGRect) -> Bool {
    touchCount == 1 && !bubble.contains(point)
  }
}
