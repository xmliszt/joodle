import SwiftUI

struct ShareDoodleCell<Content: View>: View {
  let entry: DayEntry?
  let side: CGFloat
  @ViewBuilder let content: (DayEntry?) -> Content
  @Environment(\.shareDoodleChoices) private var choices
  @Environment(\.preparedShareDrawings) private var prepared
  @State private var touchedDate: String?

  var body: some View {
    if let choices, let entry, entry.doodleCount > 1 {
      let drawings = entry.drawingBytes
      let index = choices.index(in: entry)
      let pages = VStack(spacing: 0) {
        ForEach(drawings.indices, id: \.self) { page in
          Group {
            if page == index || touchedDate == entry.dateString || prepared.contains(drawings[page]) {
              content(entry.entryForSharingDoodle(at: page))
            } else {
              Color.clear
            }
          }
          .frame(width: side, height: side)
        }
      }
      ShareDoodleReel(entry: entry, choices: choices, side: side, content: pages, touchedDate: $touchedDate)
        .id(entry.dateString)
        .accessibilityLabel(Text(verbatim: entry.dateToDisplayString + ", " + String(localized: "Doodle")))
    } else {
      content(entry)
    }
  }
}

struct ShareDoodleDrag {
  let index: Int
  let count: Int
  var reduced = false

  var animation: Animation? { reduced ? nil : .spring(duration: 0.3, bounce: 0.1) }

  func offset(pages: CGFloat) -> CGFloat {
    guard !reduced else { return 0 }
    let previous: CGFloat = index > 0 ? 1 : 0
    let next: CGFloat = index < count - 1 ? -1 : 0
    let distance = min(max(pages, next), previous)
    let excess = pages - distance
    return distance + excess / (3 + 4 * abs(excess))
  }

  func target(pages: CGFloat, velocity: CGFloat) -> Int {
    let projected = pages + velocity * 0.06
    let step = Int(min(max((projected * 1.5).rounded(), -1), 1))
    return min(max(index - step, 0), count - 1)
  }

  func adjusted(_ direction: AccessibilityAdjustmentDirection) -> Int {
    index + (direction == .increment ? 1 : -1)
  }

  static func vertical(_ velocity: CGPoint) -> Bool { abs(velocity.y) > abs(velocity.x) }
}

private struct ShareDoodleReel<Content: View>: View {
  let entry: DayEntry
  let choices: ShareDoodleChoices
  let side: CGFloat
  let content: Content
  @Binding var touchedDate: String?
  @Environment(\.accessibilityReduceMotion) private var reduced
  @Environment(\.shareDoodleHint) private var hintDate
  @AppStorage("share_doodle_hints") private var hintCount = 0
  @State private var motion = UUID()
  @State private var hint: CGFloat = 0
  @State private var offset: CGFloat = 0

  var body: some View {
    let index = choices.index(in: entry)
    let count = entry.doodleCount
    let drag = ShareDoodleDrag(index: index, count: count, reduced: reduced)
    content
      .offset(y: (hint + offset - CGFloat(index)) * side)
      .frame(width: side, height: side, alignment: .top)
      .clipped()
      .overlay {
        ShareDoodlePan { state, translation, velocity in
          let pages = translation / side
          switch state {
          case .began:
            begin()
            fallthrough
          case .changed:
            offset = drag.offset(pages: pages)
          case .ended:
            settle(at: drag.target(pages: pages, velocity: velocity / side), animation: drag.animation)
          default:
            settle(at: index, animation: drag.animation)
          }
        }
      }
      .onDisappear { choices.moving.remove(motion) }
      .task(id: hintDate) {
        guard hintDate == entry.dateString else { return }
        do { try await Task.sleep(for: .milliseconds(650)) } catch { return }
        guard ShareDoodleHint.begin(count: &hintCount, reduced: reduced) else { return }
        touchedDate = entry.dateString
        withAnimation(.easeInOut(duration: 0.28)) {
          hint = -0.28
        } completion: {
          withAnimation(.spring(duration: 0.42, bounce: 0.25)) { hint = 0 }
        }
      }
      .contentShape(.accessibility, Rectangle())
      .accessibilityElement(children: .ignore)
      .accessibilityValue(Text("\((index + 1).formatted()) of \(count)"))
      .accessibilityAdjustableAction { direction in
        begin()
        settle(at: drag.adjusted(direction), animation: drag.animation)
      }
  }

  private func begin() {
    touchedDate = entry.dateString
    choices.moving.remove(motion)
    motion = UUID()
    choices.moving.insert(motion)
    hintCount = ShareDoodleHint.limit
    hint = 0
  }

  private func settle(at index: Int, animation: Animation?) {
    let token = motion
    withAnimation(animation, completionCriteria: .removed) {
      offset = 0
      choices.choose(index, in: entry)
    } completion: {
      choices.moving.remove(token)
    }
  }
}

struct ShareDoodlePan: UIViewRepresentable {
  typealias Handle = (UIGestureRecognizer.State, CGFloat, CGFloat) -> Void
  let handle: Handle

  func makeCoordinator() -> Coordinator { Coordinator(handle: handle) }

  func makeUIView(context: Context) -> UIView {
    let view = UIView()
    let coordinator = context.coordinator
    coordinator.pan.addTarget(coordinator, action: #selector(Coordinator.update))
    coordinator.pan.delegate = coordinator
    view.addGestureRecognizer(coordinator.pan)
    return view
  }

  func updateUIView(_ uiView: UIView, context: Context) {
    context.coordinator.handle = handle
  }

  final class Coordinator: NSObject, UIGestureRecognizerDelegate {
    let pan = UIPanGestureRecognizer()
    var handle: Handle
    init(handle: @escaping Handle) { self.handle = handle }

    @objc func update() {
      handle(pan.state, pan.translation(in: pan.view).y, pan.velocity(in: pan.view).y)
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
      ShareDoodleDrag.vertical(pan.velocity(in: pan.view))
    }

    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
      other is UIPanGestureRecognizer
    }
  }
}
