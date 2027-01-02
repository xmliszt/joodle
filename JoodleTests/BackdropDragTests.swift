import SwiftUI
import Testing
@testable import Joodle

struct BackdropDragTests {
  private let start = PhotoPosition(zoom: 2, rotation: .degrees(20), offset: CGSize(width: 7, height: -4))
  private let middle = CGPoint(x: CANVAS_SIZE / 2, y: CANVAS_SIZE / 2)

  private func fingers(at point: CGPoint? = nil, angle: Double = 0, distance: CGFloat = 100) -> BackdropDrag.Contact {
    .init(midpoint: point ?? middle, angle: angle, distance: distance)
  }

  @Test func theSecondFingerCanJoinAQuickStroke() {
    var first = BackdropDrag.FirstFinger(point: .zero, timestamp: 0)
    first.moved(to: CGPoint(x: 40, y: 5))
    #expect(first.acceptsSecond(at: 0.3))
    first.moved(to: .zero)
    #expect(!first.acceptsSecond(at: 0.31))
  }

  @Test func theSecondFingerCanJoinALongPressWithinTwentyPoints() {
    var first = BackdropDrag.FirstFinger(point: .zero, timestamp: 0)
    first.moved(to: CGPoint(x: 12, y: 16))
    #expect(first.acceptsSecond(at: 1))
  }

  @Test func waitsForTheMidpointToMoveTenPoints() {
    let contact = fingers(at: CGPoint(x: 3, y: 4))
    #expect(!contact.begins(at: fingers(at: CGPoint(x: 9, y: 11))))
    #expect(contact.begins(at: fingers(at: CGPoint(x: 9, y: 12))))
  }

  @Test func aTwistCanStartWithoutTravelAcrossTheAngleSeam() {
    let contact = fingers(angle: .pi - 0.05)
    #expect(!contact.begins(at: fingers(angle: -.pi + 0.05)))
    #expect(contact.begins(at: fingers(angle: -.pi + 0.1)))
  }

  @Test func aTurnStartsAtTheCurrentAngleEvenWhenTheFirstMoveIsLarge() {
    var drag = BackdropDrag(start: start, midpoint: middle, contact: fingers(), current: fingers(angle: 0.4))
    #expect(drag.position(midpoint: middle, current: fingers(angle: 0.4)) == start)
    let result = drag.position(midpoint: middle, current: fingers(angle: 0.3))
    #expect(abs(result.rotation.radians - start.rotation.radians + 0.1) < 1e-8)
  }

  @Test(arguments: [90.0, 110])
  func aPinchStartsAloneAndUsesTheDistanceAtRecognition(distance: CGFloat) {
    #expect(!fingers().begins(at: fingers(distance: 109)))
    let current = fingers(distance: distance)
    #expect(fingers().begins(at: current))
    var drag = BackdropDrag(start: start, midpoint: middle, contact: fingers(), current: current)
    for (ratio, zoom): (CGFloat, CGFloat) in [(1.5, 3.0), (3, 4), (0.25, 1), (0.75, 1.5)] {
      let position = drag.position(midpoint: middle, current: fingers(distance: distance * ratio))
      #expect(position.zoom == zoom)
      #expect(position.rotation == start.rotation)
    }
  }

  @MainActor @Test func aPinchDuringATurnKeepsThePhotoPointBetweenTheFingers() {
    let first = CGPoint(x: middle.x - 31, y: middle.y + 9)
    var drag = BackdropDrag(start: start, midpoint: first, contact: fingers(), current: fingers(angle: 0.4))
    let camera = CameraReferenceContext()
    for (distance, zoom): (CGFloat, CGFloat) in [(109.0, 2.0), (91, 2), (114, 2), (171, 3)] {
      let current = fingers(angle: distance / 100, distance: distance)
      let next = drag.position(midpoint: middle, current: current)
      camera.setBackdropPosition(next)
      #expect(camera.backdropZoom == zoom)
      let mapped = first.applying(start.transform.inverted()).applying(next.transform)
      #expect(hypot(mapped.x - middle.x, mapped.y - middle.y) < 1e-8)
    }
  }

  @Test(arguments: [-1.0, 1.0])
  func ignoresWobbleThenFollowsReversalsAndFullTurns(direction: Double) {
    var drag = BackdropDrag(start: start, midpoint: middle, contact: fingers(), current: fingers(angle: 0.04))
    for (index, degrees) in [5.0, -5, 7.9, 8.1, 5, 0, -12, 90, 179, 200, 300, 400].enumerated() {
      let radians = direction * degrees * .pi / 180
      let position = drag.position(midpoint: CGPoint(x: middle.x + 12, y: middle.y + 7),
                                   current: fingers(angle: atan2(sin(radians), cos(radians))))
      if index < 3 {
        #expect(position.rotation == start.rotation)
        #expect(position.offset == CGSize(width: 19, height: 3))
      } else {
        #expect(abs(position.rotation.degrees - 20 - direction * (degrees - 8)) < 1e-8)
      }
    }
  }

  @Test(arguments: [true, false])
  func aPinchStartsAtTheVisibleScaleOfATurnedPhoto(alreadyTurned: Bool) {
    let initial = PhotoPosition(zoom: 1, rotation: .degrees(alreadyTurned ? 45 : 0), offset: .zero)
    let angle = alreadyTurned ? 0 : Double.pi / 4
    var drag = BackdropDrag(start: initial, midpoint: middle, contact: fingers(),
                            current: fingers(angle: 0, distance: alreadyTurned ? 120 : 100))
    if !alreadyTurned {
      _ = drag.position(midpoint: middle, current: fingers(angle: angle + BackdropDrag.tolerance, distance: 120))
    }
    let next = drag.position(midpoint: middle, current: fingers(angle: angle, distance: 132))
    #expect(abs(next.zoom - sqrt(2.0) * 1.1) < 1e-8)
  }

  @MainActor @Test func onlyFingerTurnsAcrossACreaseTick() {
    let camera = CameraReferenceContext()
    camera.backdropCreaseCount = 90
    var ticks = [Bool]()
    camera.playBackdropTick = { ticks.append($0) }
    camera.backdropRotation = .degrees(20)
    camera.resetBackdropTransform()
    camera.backdropRotation = .degrees(20)
    for angle in [20.0, 21, 22.3, 21.8, 22.6, 22.1, 21.7, 21.4] {
      camera.setBackdropRotation(.degrees(angle))
    }
    camera.backdropRotation = .degrees(23)
    camera.setBackdropRotation(.degrees(23.1))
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
    var drag = BackdropDrag(start: origin, midpoint: first, contact: fingers(), current: fingers())
    for point in [CGPoint(x: CANVAS_SIZE * 4, y: 0), last] {
      let position = drag.position(midpoint: point, current: fingers(angle: 53 * .pi / 180))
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
