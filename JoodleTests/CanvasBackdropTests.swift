import Testing
import UIKit

@testable import Joodle

@MainActor
struct CanvasBackdropTests {
  @Test func anEnteringStripProtectsAPickedPhoto() {
    let camera = CameraReferenceContext()
    camera.strip.install(stop: .tracing, layout: .init(), reduced: false, animated: true)
    #expect(camera.photoIsArriving())
    camera.reset()
  }

  @Test func aSecondShutterTapIsIgnoredEvenWithoutAStrip() async {
    let camera = CameraReferenceContext()
    camera.mode = .live
    await camera.capture()
    camera.strip.reset()
    let now = CACurrentMediaTime()
    #expect(camera.photoIsArriving(at: now + 0.5))
    #expect(!camera.photoIsArriving(at: now + 0.6))
    camera.reset()
    #expect(!camera.photoIsArriving(at: now))
  }

  @Test func onlyTheImmediateEdgePullCanBeginAlongsideTheTap() {
    let view = CanvasBackdrop.BackdropView()
    let tap = UITapGestureRecognizer()
    #expect(view.gestureRecognizer(tap, shouldRecognizeSimultaneouslyWith: ImmediateEdgePanRecognizer()))
    #expect(!view.gestureRecognizer(tap, shouldRecognizeSimultaneouslyWith: UIPanGestureRecognizer()))
  }

  @Test func anEdgeTapAllowsFourPointsOfFingerMovement() {
    let start = CGPoint(x: 24, y: 610)
    #expect(!EdgeTapRecognizer.isPull(from: start, to: CGPoint(x: 24, y: 606)))
    #expect(EdgeTapRecognizer.isPull(from: start, to: CGPoint(x: 21, y: 607)))
  }

  @Test(arguments: [1, 2])
  func onlyALoneTouchCanDismiss(_ count: Int) {
    #expect(CanvasBackdrop.acceptsTap(touchCount: count, at: .zero, bubble: .null) == (count == 1))
  }

  @Test func aDepartingBubbleDoesNotClearItsReplacement() {
    let manager = FeatureTipManager()
    let frame = CGRect(x: 10, y: 20, width: 100, height: 44)
    manager.bubbleFrame = frame
    manager.removeBubble(at: .zero)
    #expect(manager.bubbleFrame == frame)
    manager.removeBubble(at: frame)
    #expect(manager.bubbleFrame.isNull)
  }

  @Test func onlyAVisibleTipReservesSpace() {
    let frame = CGRect(x: 10, y: 20, width: 100, height: 44)
    #expect(FeatureTipOverlayView.visibleFrame(frame, opacity: 0).isNull)
    #expect(FeatureTipOverlayView.visibleFrame(frame, opacity: 0.5) == frame)
  }

  @Test func aTipProtectsOnlyItsOwnFrame() {
    let bubble = CGRect(x: 10, y: 20, width: 100, height: 44)
    #expect(!CanvasBackdrop.acceptsTap(touchCount: 1, at: CGPoint(x: 10, y: 30), bubble: bubble))
    #expect(CanvasBackdrop.acceptsTap(touchCount: 1, at: CGPoint(x: 9, y: 30), bubble: bubble))
  }
}
