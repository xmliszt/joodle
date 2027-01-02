import SwiftUI
import Testing
@testable import Joodle

struct BackdropDragTests {
  private let start = PhotoPosition(zoom: 2, rotation: .degrees(20), offset: CGSize(width: 7, height: -4))
  private let middle = CGPoint(x: CANVAS_SIZE / 2, y: CANVAS_SIZE / 2)

  @Test func waitsForTheMidpointToMoveTenPoints() {
    let contact = BackdropDrag.Contact(midpoint: CGPoint(x: 3, y: 4), angle: 0)
    #expect(!contact.begins(at: CGPoint(x: 9, y: 11), angle: 0))
    #expect(contact.begins(at: CGPoint(x: 9, y: 12), angle: 0))
  }

  @Test func aTwistCanStartWithoutTravelAcrossTheAngleSeam() {
    let contact = BackdropDrag.Contact(midpoint: middle, angle: .pi - 0.05)
    #expect(!contact.begins(at: middle, angle: -.pi + 0.05))
    #expect(contact.begins(at: middle, angle: -.pi + 0.1))
  }

  @Test func aTurnStartsAtTheCurrentAngleEvenWhenTheFirstMoveIsLarge() {
    let contact = BackdropDrag.Contact(midpoint: middle, angle: 0)
    var drag = BackdropDrag(start: start, midpoint: middle, angle: 0.4, contact: contact)
    #expect(drag.position(midpoint: middle, angle: 0.4) == start)
    #expect(abs(drag.position(midpoint: middle, angle: 0.3).rotation.radians - start.rotation.radians + 0.1) < 1e-8)
  }

  @Test(arguments: [-1.0, 1.0])
  func ignoresWobbleThenFollowsReversalsAndFullTurns(direction: Double) {
    var drag = BackdropDrag(start: start, midpoint: middle, angle: 0.04, contact: .init(midpoint: middle, angle: 0))
    for (index, degrees) in [5.0, -5, 7.9, 8.1, 5, 0, -12, 90, 179, 200, 300, 400].enumerated() {
      let radians = direction * degrees * .pi / 180
      let position = drag.position(midpoint: CGPoint(x: middle.x + 12, y: middle.y + 7),
                                   angle: atan2(sin(radians), cos(radians)))
      if index < 3 {
        #expect(position.rotation == start.rotation)
        #expect(position.offset == CGSize(width: 19, height: 3))
      } else {
        #expect(abs(position.rotation.degrees - 20 - direction * (degrees - 8)) < 1e-8)
      }
    }
  }

  @MainActor @Test func onlyFingerTurnsAcrossACreaseTick() {
    let camera = CameraReferenceContext()
    camera.backdropCreaseCount = 90
    var ticks = [Bool]()
    camera.playBackdropTick = { ticks.append($0) }
    camera.backdropRotation = .degrees(20)
    camera.resetBackdropTransform()
    camera.backdropRotation = .degrees(20)
    for angle in [20.0, 21, 23, 24, 21] {
      camera.setBackdropRotation(.degrees(angle))
    }
    #expect(ticks == [false, false])
  }

  @Test(arguments: [1.0, 1.2, 2, 4])
  @MainActor func keepsTheSamePhotoPointUntilTheEdgeAndReturns(zoom: CGFloat) {
    let camera = CameraReferenceContext()
    camera.setBackdropZoom(zoom)
    var origin = start
    origin.zoom = zoom
    origin.rotation = .zero
    let first = CGPoint(x: middle.x - 17, y: middle.y + 11)
    let last = CGPoint(x: middle.x + 5, y: middle.y - 3)
    var drag = BackdropDrag(start: origin, midpoint: first, angle: 0, contact: .init(midpoint: first, angle: 0))
    for point in [CGPoint(x: CANVAS_SIZE * 4, y: 0), last] {
      let position = drag.position(midpoint: point, angle: 53 * .pi / 180)
      camera.setBackdropRotation(position.rotation, offset: position.offset)
      if point != last || zoom < 1.4 {
        #expect(camera.backdropOffset.width == camera.backdropTranslationRange)
      } else {
        #expect(camera.backdropOffset == position.offset)
      }
      let mapped = first.applying(origin.transform.inverted()).applying(position.transform)
      #expect(hypot(mapped.x - point.x, mapped.y - point.y) < 1e-8)
    }
  }
}
