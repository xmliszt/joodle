import SwiftUI
import Testing
@testable import Joodle

@MainActor
struct StickerGestureTests {
  private let layout = StickerEditorLayout(size: CGSize(width: 375, height: 647), regular: false, eligible: true, tip: false)
  private let window: UIWindow
  private let view = UIView()

  init() throws {
    let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
    window = UIWindow(windowScene: scene)
    window.addSubview(view)
  }

  private final class Touch: UITouch {
    var point = CGPoint.zero
    override func location(in view: UIView?) -> CGPoint { point }
  }

  private final class Tap: UITapGestureRecognizer {
    var touches = 0
    override var numberOfTouches: Int { touches }
  }

  private final class Pan: UIPanGestureRecognizer {
    var point = CGPoint.zero
    private var phase = UIGestureRecognizer.State.possible
    override var state: UIGestureRecognizer.State {
      get { phase }
      set { phase = newValue }
    }
    override func location(in view: UIView?) -> CGPoint { point }
  }

  @Test(arguments: [-1, 1], [nil, -1, 0, 1])
  func neighborTapKeepsItsSlot(slot: Int, otherSlot: Int?) throws {
    var taps: [Int] = []
    let coordinator = StickerGesture(layout: layout, tap: { taps.append($0) }, lift: {}, move: { _ in },
                                    release: { _ in }, swipe: { _ in }, endSwipe: { _ in }).makeCoordinator()
    let tap = Tap()
    let hold = UILongPressGestureRecognizer()
    view.addGestureRecognizer(tap)
    view.addGestureRecognizer(hold)
    let touch = Touch()
    touch.point.x = layout.carousel.midX + CGFloat(slot) * layout.stride
    #expect(coordinator.gestureRecognizer(tap, shouldReceive: touch))
    #expect(!coordinator.gestureRecognizer(hold, shouldReceive: touch))
    if let otherSlot {
      tap.touches = 1
      touch.point.x = layout.carousel.midX + CGFloat(otherSlot) * layout.stride
      #expect(!coordinator.gestureRecognizer(tap, shouldReceive: touch))
    }
    tap.state = .ended
    coordinator.tap(tap)
    #expect(taps == [slot])
    tap.touches = 0
    touch.point.x = layout.carousel.midX
    #expect(!coordinator.gestureRecognizer(tap, shouldReceive: touch))
    #expect(coordinator.gestureRecognizer(hold, shouldReceive: touch))
  }

  enum PanDelivery: CaseIterable {
    case cancelled, dismantled, finalOnly
  }

  @Test(arguments: PanDelivery.allCases)
  func panIgnoresLateEnds(delivery: PanDelivery) throws {
    let mouth = StickerMouth(frame: layout.pouch)
    let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    let preferences = try #require(UserDefaults(suiteName: directory.lastPathComponent))
    let store = try StickerCollection(container: directory)
    defer {
      preferences.removePersistentDomain(forName: directory.lastPathComponent)
      try? FileManager.default.removeItem(at: directory)
    }
    let data = try JSONEncoder().encode([PathData(points: [.zero, CGPoint(x: 200, y: 200)])])
    let image = try StickerRenderer(drawingData: data, inkColor: .blue).image(for: .original)
    let draft = StickerAnimationPreview()
    var insertion = StickerInsertion()
    var releases: [CGPoint?] = []
    var moves: [CGPoint] = []
    let coordinator = StickerGesture(layout: layout, tap: { _ in Issue.record("Unexpected tap") },
      lift: { insertion.lift(draft) }, move: { moves.append($0) }, release: { point in
        releases.append(point)
        insertion.save(draft, trigger: .release(point, mouth), image: image, store: { store },
                       preferences: preferences, announce: { _ in })
      }, swipe: { _ in Issue.record("Unexpected swipe") }, endSwipe: { _ in Issue.record("Unexpected turn") }
    ).makeCoordinator()
    let pan = Pan()
    view.addGestureRecognizer(pan)
    pan.delegate = coordinator
    let touch = Touch()
    touch.point = CGPoint(x: layout.carousel.midX, y: layout.carousel.midY)
    pan.point = mouth.center()
    func send(_ state: UIGestureRecognizer.State) {
      pan.state = state
      coordinator.pan(pan)
    }
    try #require(coordinator.gestureRecognizer(pan, shouldReceive: touch))
    if delivery != .finalOnly {
      send(.began)
      #expect(insertion.phase == .lifting)
    }
    let expected: [CGPoint?]
    switch delivery {
    case .cancelled:
      send(.cancelled)
      #expect(insertion.phase == .editing)
      expected = [nil]
    case .dismantled:
      StickerGesture.dismantleUIView(view, coordinator: coordinator)
      #expect(pan.delegate == nil)
      expected = []
    case .finalOnly:
      send(.ended)
      #expect(insertion.phase == .flying)
      expected = [pan.point]
    }
    send(.ended)
    #expect(moves == [pan.point])
    #expect(releases == expected)
    #expect(try store.stickers().count == (delivery == .finalOnly ? 1 : 0))
  }
}
