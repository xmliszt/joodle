import SwiftUI

struct StickerGesture: UIViewRepresentable {
  let lift: () -> Void
  let move: (CGPoint) -> Void
  let release: (CGPoint?) -> Void
  let swipe: (CGFloat) -> Void
  let endSwipe: (CGFloat?) -> Void

  func makeCoordinator() -> Coordinator { Coordinator(self) }

  func makeUIView(context: Context) -> UIView {
    let view = UIView()
    let hold = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.hold))
    hold.minimumPressDuration = 0.32
    let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.pan))
    pan.delegate = context.coordinator
    pan.maximumNumberOfTouches = 1
    pan.require(toFail: hold)
    view.addGestureRecognizer(hold)
    view.addGestureRecognizer(pan)
    return view
  }

  func updateUIView(_ view: UIView, context: Context) { context.coordinator.input = self }

  @MainActor
  final class Coordinator: NSObject, UIGestureRecognizerDelegate {
    var input: StickerGesture
    init(_ input: StickerGesture) { self.input = input }

    @objc func hold(_ sender: UILongPressGestureRecognizer) {
      let location = sender.location(in: sender.view)
      switch sender.state {
      case .began: input.lift()
      case .changed: input.move(location)
      case .ended: input.release(location)
      case .cancelled, .failed: input.release(nil)
      default: break
      }
    }

    func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
      guard let pan = recognizer as? UIPanGestureRecognizer else { return false }
      let delta = pan.translation(in: pan.view)
      return abs(delta.x) > abs(delta.y)
    }

    @objc func pan(_ sender: UIPanGestureRecognizer) {
      switch sender.state {
      case .began, .changed: input.swipe(sender.translation(in: sender.view).x)
      case .ended:
        input.swipe(sender.translation(in: sender.view).x)
        input.endSwipe(sender.velocity(in: sender.view).x)
      case .cancelled: input.endSwipe(nil)
      default: break
      }
    }
  }
}

struct StickerDragCue: View {
  let label: CGRect
  let pouch: CGRect
  let sticker: CGRect
  let wide: Bool
  let moving: Bool

  var body: some View {
    TimelineView(.animation(minimumInterval: 1 / 9, paused: !moving)) { timeline in
      Canvas { context, contextSize in
        let phase = moving ? timeline.date.timeIntervalSinceReferenceDate * 5 : 0
        let side = min(sticker.width, sticker.height)
        let first = CGPoint(x: wide ? label.minX - 14 : label.maxX + 6, y: label.midY - 2)
        let seal = StickerMouth(frame: pouch).center(at: wide ? 0.72 : 0.76)
        let second = CGPoint(x: wide ? label.maxX + 10 : max(label.minX + 8, label.midX - 88), y: label.maxY - 5)
        let tip = CGPoint(x: sticker.midX - side * 0.15, y: sticker.midY - side * 0.4)
        for (start, end) in [(first, seal), (second, tip)] {
          let path = !wide && end == seal && pouch.maxX >= start.x
            ? pouchArrow(start: start, end: end, phase: phase, right: contextSize.width - 11)
            : arrow(start: start, end: end, phase: phase)
          context.stroke(path, with: .color(.primary.opacity(0.85)),
                         style: StrokeStyle(lineWidth: 2.15, lineCap: .round, lineJoin: .round))
        }
      }
    }
    .accessibilityHidden(true).allowsHitTesting(false)
  }

  private func pouchArrow(start: CGPoint, end: CGPoint, phase: Double, right: CGFloat) -> Path {
    let space = min(72, right - pouch.maxX)
    let x = pouch.maxX + space * 0.55
    let y = start.y - pouch.height * 0.43 + 2 * sin(phase)
    let r = min(14, space * 0.20, pouch.height / 12) + cos(phase)
    var path = Path()
    path.move(to: start)
    path.addCurve(to: CGPoint(x: x, y: y),
                  control1: CGPoint(x: x + 2 * r, y: start.y),
                  control2: CGPoint(x: x + 2 * r, y: y + 3 * r))
    path.addCurve(to: CGPoint(x: x - 1.8 * r, y: y + 0.45 * r),
                  control1: CGPoint(x: x - r, y: y - 1.3 * r),
                  control2: CGPoint(x: x - 2.2 * r, y: y - 0.55 * r))
    path.addCurve(to: CGPoint(x: x, y: y),
                  control1: CGPoint(x: x - 1.48 * r, y: y + 1.4 * r),
                  control2: CGPoint(x: x - 0.49 * r, y: y + r))
    path.addCurve(to: end, control1: CGPoint(x: x + 2 * r, y: y - 4 * r),
                  control2: CGPoint(x: x + r, y: end.y - min(54, pouch.height * 0.19)))
    path.addLine(to: CGPoint(x: end.x + 9, y: end.y - 10))
    path.move(to: end)
    path.addLine(to: CGPoint(x: end.x + 13, y: end.y + 3))
    return path
  }

  private func arrow(start: CGPoint, end: CGPoint, phase: Double) -> Path {
    let length = max(1, hypot(end.x - start.x, end.y - start.y))
    let loop = min(length, 150)
    let turn = end.y < start.y ? -1.0 : 1.0
    let wobble = 1.5 * sin(phase)
    let center = length * 0.42 + 1.8 * cos(phase)
    var path = Path()
    path.move(to: .zero)
    path.addCurve(to: CGPoint(x: center + loop * 0.055, y: -loop * 0.098 + wobble),
                  control1: CGPoint(x: length * 0.11, y: -loop * 0.156),
                  control2: CGPoint(x: center - loop * 0.105, y: -loop * 0.214 + wobble))
    path.addCurve(to: CGPoint(x: center - loop * 0.028, y: loop * 0.078 + wobble),
                  control1: CGPoint(x: center + loop * 0.15, y: -loop * 0.034 + wobble),
                  control2: CGPoint(x: center + loop * 0.074, y: loop * 0.077 + wobble))
    path.addCurve(to: CGPoint(x: center - loop * 0.005, y: -loop * 0.129 + wobble),
                  control1: CGPoint(x: center - loop * 0.145, y: loop * 0.083 + wobble),
                  control2: CGPoint(x: center - loop * 0.169, y: -loop * 0.076 + wobble))
    path.addCurve(to: CGPoint(x: length, y: 0),
                  control1: CGPoint(x: center + loop * 0.134, y: -loop * 0.166 + wobble),
                  control2: CGPoint(x: length - loop * 0.174, y: -loop * 0.088))
    let head = min(16, loop * 0.19)
    path.addLine(to: CGPoint(x: length - head, y: head * 0.09))
    path.move(to: CGPoint(x: length, y: 0))
    path.addLine(to: CGPoint(x: length - head * 0.68, y: -head * 0.86))
    return path.applying(CGAffineTransform(translationX: start.x, y: start.y)
      .rotated(by: atan2(end.y - start.y, end.x - start.x))
      .scaledBy(x: 1, y: turn))
  }
}
