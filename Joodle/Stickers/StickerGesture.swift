import SwiftUI

struct StickerGesture: UIViewRepresentable {
  let lift: () -> Void
  let move: (CGPoint) -> Void
  let release: (CGPoint?) -> Void
  let swipe: (CGFloat) -> Void
  let cycle: (Int) -> Void

  func makeCoordinator() -> Coordinator { Coordinator(self) }

  func makeUIView(context: Context) -> UIView {
    let view = UIView()
    let hold = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.hold))
    hold.minimumPressDuration = 0.32
    let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.pan))
    pan.require(toFail: hold)
    view.addGestureRecognizer(hold)
    view.addGestureRecognizer(pan)
    return view
  }

  func updateUIView(_ view: UIView, context: Context) { context.coordinator.input = self }

  @MainActor
  final class Coordinator {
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

    @objc func pan(_ sender: UIPanGestureRecognizer) {
      let delta = sender.translation(in: sender.view)
      switch sender.state {
      case .changed: input.swipe(delta.x)
      case .ended:
        if abs(delta.x) > abs(delta.y), abs(delta.x) > 38 || abs(sender.velocity(in: sender.view).x) > 480 {
          input.cycle(delta.x < 0 ? 1 : -1)
        }
        input.swipe(0)
      case .failed, .cancelled: input.swipe(0)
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
      Canvas { context, _ in
        let phase = moving ? timeline.date.timeIntervalSinceReferenceDate * 5 : 0
        let side = min(sticker.width, sticker.height)
        let first = CGPoint(x: wide ? label.minX - 14 : label.maxX + 6, y: label.midY - 2)
        let seal = wide
          ? CGPoint(x: pouch.maxX - pouch.width * 0.28, y: pouch.minY + 4)
          : CGPoint(x: pouch.maxX - 3, y: pouch.maxY - 43)
        let second = CGPoint(x: wide ? label.maxX + 10 : max(label.minX + 8, label.midX - 88), y: label.maxY - 5)
        let tip = CGPoint(x: sticker.midX - side * 0.15, y: sticker.midY - side * 0.4)
        for (start, end) in [(first, seal), (second, tip)] {
          let path = arrow(start: start, end: end, phase: phase)
          context.stroke(path, with: .color(.primary.opacity(0.85)),
                         style: StrokeStyle(lineWidth: 2.15, lineCap: .round, lineJoin: .round))
        }
      }
    }
    .accessibilityHidden(true).allowsHitTesting(false)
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
