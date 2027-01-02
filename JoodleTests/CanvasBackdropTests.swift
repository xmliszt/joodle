import Testing
import UIKit

@testable import Joodle

@MainActor
struct CanvasBackdropTests {
  @Test(arguments: [1, 2, 3])
  func onlyALoneTouchCanDismiss(_ count: Int) {
    #expect(CanvasBackdrop.acceptsTap(touchCount: count, at: .zero, bubble: .null) == (count == 1))
  }

  @Test func aTipProtectsOnlyItsOwnFrame() {
    let bubble = CGRect(x: 10, y: 20, width: 100, height: 44)
    #expect(!CanvasBackdrop.acceptsTap(touchCount: 1, at: CGPoint(x: 10, y: 30), bubble: bubble))
    #expect(CanvasBackdrop.acceptsTap(touchCount: 1, at: CGPoint(x: 9, y: 30), bubble: bubble))
  }
}
