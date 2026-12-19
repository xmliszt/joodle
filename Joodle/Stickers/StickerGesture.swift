import SwiftUI

struct StickerGesture: UIViewRepresentable {
  let layout: StickerEditorLayout
  let tap: (Int) -> Void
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
    pan.maximumNumberOfTouches = 1
    let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tap))
    hold.delegate = context.coordinator
    pan.delegate = context.coordinator
    tap.delegate = context.coordinator
    view.addGestureRecognizer(tap)
    view.addGestureRecognizer(hold)
    view.addGestureRecognizer(pan)
    return view
  }

  func updateUIView(_ view: UIView, context: Context) { context.coordinator.input = self }

  static func dismantleUIView(_ view: UIView, coordinator: Coordinator) {
    for recognizer in view.gestureRecognizers ?? [] where recognizer.delegate === coordinator {
      recognizer.removeTarget(coordinator, action: nil)
      recognizer.delegate = nil
    }
    coordinator.reset()
  }

  struct Contact {
    let startInWindow: CGPoint
    let slot: Int

    func translation(to pointInWindow: CGPoint) -> CGPoint {
      CGPoint(x: pointInWindow.x - startInWindow.x, y: pointInWindow.y - startInWindow.y)
    }
  }

  enum Route {
    case lift, swipe

    static func resolve(_ delta: CGPoint, vertical: Bool, current: Self?, fromCenter: Bool, overPouch: Bool) -> Self? {
      if !fromCenter { return .swipe }
      if overPouch { return .lift }
      if let current { return current }
      let travel = vertical ? delta.y : delta.x
      let toward = vertical ? -delta.x : -delta.y
      guard max(abs(travel), abs(toward)) >= 4 else { return nil }
      return toward > abs(travel) * 0.65 ? .lift : .swipe
    }
  }

  @MainActor
  final class Coordinator: NSObject, UIGestureRecognizerDelegate {
    private var contact: Contact?
    private var tappedSlot = 0
    private var route: Route?
    var input: StickerGesture
    init(_ input: StickerGesture) { self.input = input }

    func reset() {
      contact = nil
      tappedSlot = 0
      route = nil
    }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
      guard let window = recognizer.view?.window else { return false }
      let point = touch.location(in: recognizer.view)
      let slot = input.layout.slot(at: point)
      if recognizer is UILongPressGestureRecognizer { return slot == 0 }
      guard recognizer.numberOfTouches == 0 else { return false }
      if recognizer is UITapGestureRecognizer {
        guard slot != 0 else { return false }
        tappedSlot = slot
        return true
      }
      contact = Contact(startInWindow: touch.location(in: window), slot: slot)
      route = nil
      return true
    }

    @objc func tap(_ sender: UITapGestureRecognizer) {
      defer { reset() }
      if sender.state == .ended { input.tap(tappedSlot) }
    }

    @objc func hold(_ sender: UILongPressGestureRecognizer) {
      defer { if sender.state != .began && sender.state != .changed { reset() } }
      guard let window = sender.view?.window else { return }
      let location = input.layout.position(inWindow: sender.location(in: window))
      switch sender.state {
      case .began: input.lift()
      case .changed: input.move(location)
      case .ended: input.release(location)
      case .cancelled, .failed: input.release(nil)
      default: break
      }
    }

    @objc func pan(_ sender: UIPanGestureRecognizer) {
      defer { if sender.state != .began && sender.state != .changed { reset() } }
      guard let window = sender.view?.window, let contact else { return }
      let layout = input.layout
      let point = sender.location(in: window)
      let location = layout.position(inWindow: point)
      let delta = contact.translation(to: point)
      let travel = layout.vertical ? delta.y : delta.x
      if sender.state != .cancelled, sender.state != .failed {
        let next = Route.resolve(delta, vertical: layout.vertical, current: route, fromCenter: contact.slot == 0,
                                 overPouch: StickerMouth(frame: layout.pouch).accepts(location, opened: false))
        if next == .lift, route != .lift {
          input.lift()
          if sender.state == .ended { input.move(location) }
        }
        route = next
      }
      guard let route else { return }
      switch sender.state {
      case .began, .changed:
        if route == .lift { input.move(location) } else { input.swipe(travel) }
      case .ended:
        if route == .lift {
          input.release(location)
        } else {
          let velocity = sender.velocity(in: window)
          input.swipe(travel)
          input.endSwipe(layout.vertical ? velocity.y : velocity.x)
        }
      case .cancelled, .failed:
        if route == .lift { input.release(nil) } else { input.endSwipe(nil) }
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
        let seal = StickerMouth(frame: pouch).position(wide ? CGPoint(x: 0.82, y: 0.14) : CGPoint(x: 0.76, y: 0.88))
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
