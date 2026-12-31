import SwiftUI
import Testing

@testable import Joodle

struct PhotoStripLayoutTests {
  private func strip(_ fixture: LayoutFixture, rulerEdge: HorizontalEdge = .trailing) -> PhotoStripLayout? {
    let context = fixture.context
    let spec = LayoutSpec.resolve(context)
    let panel = CGRect(x: 479.5, y: 0, width: 387.5, height: 669)
    return spec.photoStrip(
      in: context, container: spec.canvasContainer(in: context, dockedTo: panel), rulerEdge: rulerEdge)
  }

  private static func window(_ width: CGFloat, _ height: CGFloat) -> LayoutFixture {
    var fixture = LayoutFixture.iPadPro11
    fixture = LayoutFixture(
      name: "iPad window \(width) × \(height)", size: CGSize(width: width, height: height),
      safeArea: fixture.safeArea, modelName: fixture.modelName, idiom: .pad, reportedCornerRadius: nil,
      screenSize: fixture.size)
    return fixture
  }

  private static let iPhone13Mini = LayoutFixture(
    name: "iPhone 13 mini", size: CGSize(width: 375, height: 812),
    safeArea: EdgeInsets(top: 50, leading: 0, bottom: 34, trailing: 0),
    modelName: "iPhone 13 mini", idiom: .phone, reportedCornerRadius: 44)
  private static let iPhone14 = LayoutFixture(
    name: "iPhone 14", size: CGSize(width: 390, height: 844),
    safeArea: EdgeInsets(top: 47, leading: 0, bottom: 34, trailing: 0),
    modelName: "iPhone 14", idiom: .phone, reportedCornerRadius: 47)

  @Test(arguments: [
    (.iPhone17, .bottom, 108, 12), (.iPhone17ProMax, .bottom, 108, 12), (iPhone14, .bottom, 104, 12),
    (iPhone13Mini, .bottom, 91, 12), (.iPhoneSE, .bottom, 57, 0),
    (.duoCover, .bottom, 72, 12), (.duoBook, .bottom, 61, 12), (.duoInnerPortrait, .bottom, 86, 12),
    (.duoSplitViewLeft, .bottom, 66, 12), (.duoSplitViewRight, .bottom, 66, 12),
    (.iPadMini, .bottom, 92, 12), (.iPadPro11, .bottom, 89, 12), (.iPadPro13, .bottom, 97, 12),
    (.splitViewThird, .bottom, 108, 12),
  ] as [(LayoutFixture, Edge, CGFloat, CGFloat)])
  func aStepIsAsLongAsAPictureOrHalfOfTheRoomThatTheOverpullLeaves(
    fixture: LayoutFixture, edge: Edge, pitch: CGFloat, outward: CGFloat
  ) throws {
    let strip = try #require(strip(fixture))
    #expect(strip.edge == edge && strip.pitch == pitch && strip.outward == outward, "\(fixture.name): \(strip)")
  }

  @Test(arguments: [(CGFloat(108), CGFloat(0)), (84, 0), (83, 0.5), (57, 13.5)])
  func aShortStepLeavesOutTheEndOfThePictureSoThatItsMiddleShows(pitch: CGFloat, cropped: CGFloat) {
    #expect(PhotoStripLayout(pitch: pitch).cropped == cropped)
  }

  @Test func onAShortStripTheArrowStandsAwayFromTheRuler() {
    #expect(strip(.iPhoneSE)?.arrowEdge == .leading)
    #expect(strip(.iPhoneSE, rulerEdge: .leading)?.arrowEdge == .trailing)
    #expect(strip(.iPhone17)?.arrowEdge == .trailing)
  }

  @Test(arguments: [(LayoutFixture.iPadPro11.landscape, CGFloat(108)), (.iPadMini.landscape, 108), (.iPadPro13.landscape, 106)])
  func aSidewaysIPadPullsToTheSideWithoutTheRuler(fixture: LayoutFixture, pitch: CGFloat) {
    let middle = LayoutSpec.resolve(fixture.context).canvasContainer(in: fixture.context).expandedCenterY
    #expect(strip(fixture) == PhotoStripLayout(edge: .leading, pitch: pitch, centerY: middle), "\(fixture.name)")
    #expect(strip(fixture, rulerEdge: .leading)
      == PhotoStripLayout(edge: .trailing, pitch: pitch, centerY: middle), "\(fixture.name)")
  }

  @Test(arguments: [HorizontalEdge.leading, .trailing])
  func anOpenDuoPullsAwayFromTheSensorsOnBothRulerSides(rulerEdge: HorizontalEdge) {
    #expect(strip(.duoInnerLandscape, rulerEdge: rulerEdge)
      == PhotoStripLayout(edge: .leading, pitch: 57, outward: 8, centerY: 317.5, arrowEdge: .leading))
    var turned = LayoutFixture.duoInnerLandscape
    turned.safeArea = EdgeInsets(top: 0, leading: ScreenHardware.Duo.sensorBarWidth, bottom: 34, trailing: 0)
    turned.verticalBarEdge = .leading
    #expect(strip(turned, rulerEdge: rulerEdge)
      == PhotoStripLayout(edge: .trailing, pitch: 57, outward: 8, centerY: 317.5))
  }

  @Test func aHalfFoldedDuoPullsLeftAcrossTheRuler() {
    #expect(strip(.duoTabletop) == PhotoStripLayout(
      edge: .leading, pitch: 57, outward: 0, centerY: 669, arrowEdge: .leading, crossedRuler: .leading))
  }

  @Test(arguments: [window(500, 380), window(620, 500)])
  func aSmallWindowHasNoStrip(fixture: LayoutFixture) {
    #expect(strip(fixture) == nil, "\(fixture.name)")
  }

  @Test(arguments: [
    (LayoutFixture.iPadMini.landscape, CGFloat(755), CGFloat(404), CGFloat(363)),
    (.iPadPro11.landscape, 798.5, 494, 453), (.iPadPro13.landscape, 917, 700, 659),
  ])
  func twoThirdsOfASidewaysIPadGive41PointsToTheStrip(
    screen: LayoutFixture, width: CGFloat, largest: CGFloat, side: CGFloat
  ) {
    var fixture = Self.window(width, screen.size.height)
    fixture.safeArea = screen.safeArea
    let context = fixture.context, spec = LayoutSpec.resolve(context)
    let before = spec.largestCanvasContainer(in: context), after = spec.canvasContainer(in: context)
    #expect(spec.canvasDisplaySide(in: before) == largest, "\(screen.name)")
    #expect(spec.canvasDisplaySide(in: after) == side, "\(screen.name)")
    #expect(after.expandedWidth == before.expandedWidth - 41, "\(screen.name)")
    #expect(after.horizontalInset == before.horizontalInset + 20.5, "\(screen.name)")
    #expect(strip(fixture) == PhotoStripLayout(pitch: 57, outward: 0, arrowEdge: .leading), "\(screen.name)")
  }

  @Test func onlyAWindowWithoutAStripMakesRoomAndOnlyFromBelow() {
    var changed = 0, withoutStrip = 0
    for width in stride(from: CGFloat(320), through: 1400, by: 20) {
      for height in stride(from: CGFloat(380), through: 1400, by: 20) {
        let fixture = Self.window(width, height), context = fixture.context
        let spec = LayoutSpec.resolve(context)
        let before = spec.largestCanvasContainer(in: context), after = spec.canvasContainer(in: context)
        guard spec.photoStrip(in: context, container: before, rulerEdge: .trailing) == nil else {
          #expect(after == before && !after.madeRoomForPhotoStrip, "\(fixture.name)")
          continue
        }
        let old = canvas(before, in: spec), new = canvas(after, in: spec)
        let promptBelow = LayoutSpec.promptHeight / (before.expandedCenterY == nil ? 1 : 2)
        let missing = 138 - (height - context.safeArea.bottom - old.bottom - promptBelow)
        let spare = min(max(spec.canvasBottomInset(in: before) - 16, 0), missing)
        guard missing - spare <= 41 else {
          withoutStrip += 1
          #expect(after == before && strip(fixture) == nil, "\(fixture.name)")
          continue
        }
        changed += 1
        #expect(after.madeRoomForPhotoStrip, "\(fixture.name)")
        #expect(new.top == old.top && new.bottom == old.bottom - missing, "\(fixture.name)")
        #expect(new.side == old.side - (missing - spare), "\(fixture.name)")
        let width = before.expandedCenterY == nil
          ? before.expandedWidth : max(before.expandedWidth - (missing - spare), LayoutSpec.minimumCanvasToolbarContainerWidth)
        #expect(after.expandedWidth == width, "\(fixture.name)")
        #expect(after.horizontalInset * 2 + after.expandedWidth == before.horizontalInset * 2 + before.expandedWidth)
        for edge in [HorizontalEdge.leading, .trailing] {
          #expect(strip(fixture, rulerEdge: edge)?.edge == .bottom, "\(fixture.name)")
          #expect(strip(fixture, rulerEdge: edge)?.pitch == 57, "\(fixture.name)")
        }
      }
    }
    #expect(changed > 0 && withoutStrip > 0)
  }

  @Test func halfOfASidewaysIPadMiniGivesOnlySpaceBelowTheCanvasToTheStrip() {
    let fixture = Self.window(561.5, 744), context = fixture.context
    let spec = LayoutSpec.resolve(context), container = spec.canvasContainer(in: context)
    #expect(spec.canvasDisplaySide(in: container) == 342)
    #expect(spec.canvasBottomInset(in: spec.largestCanvasContainer(in: context)) == 99.75)
    #expect(spec.canvasBottomInset(in: container) == 50)
    #expect(strip(fixture) == PhotoStripLayout(pitch: 57, outward: 0, arrowEdge: .leading))
  }

  @Test func aTutorialCanvasKeepsItsSizeWithoutRoomForAStrip() {
    let context = Self.window(798.5, 834).context
    var spec = LayoutSpec.resolve(context)
    spec.makesRoomForPhotoStrip = false
    #expect(spec.canvasContainer(in: context) == spec.largestCanvasContainer(in: context))
  }

  @Test func aPhoneWithoutRoomForAStripKeepsItsCanvas() {
    var context = LayoutFixture.iPhoneSE.context
    context.size.height = 640
    let spec = LayoutSpec.resolve(context), container = spec.canvasContainer(in: context)
    #expect(spec.photoStrip(in: context, container: container, rulerEdge: .trailing) == nil)
    #expect(spec.canvasDisplaySide(in: container) == 339)
  }

  private func canvas(
    _ container: CanvasContainerMetrics, in spec: LayoutSpec
  ) -> (side: CGFloat, top: CGFloat, bottom: CGFloat) {
    let side = spec.canvasDisplaySide(in: container)
    let height = spec.canvasTopSpace + side + spec.canvasBottomInset(in: container)
    let top = container.expandedCenterY.map { $0 - height / 2 } ?? container.topOffset
    return (side, top, top + height)
  }

  @Test func aStepAlwaysEndsInsideTheRoomItWasChosenFor() {
    for width in stride(from: CGFloat(320), through: 1400, by: 20) {
      for height in stride(from: CGFloat(380), through: 1400, by: 20) {
        let fixture = Self.window(width, height), context = fixture.context
        let spec = LayoutSpec.resolve(context), container = spec.canvasContainer(in: context)
        guard let layout = strip(fixture) else { continue }
        let end = layout.length + layout.outward
        #expect(layout.outward >= 0 && layout.outward <= 12)
        if layout.edge == .bottom {
          let chrome = spec.canvasTopSpace + spec.canvasBottomInset(in: container) + LayoutSpec.promptHeight
          let glass = chrome + spec.canvasDisplaySide(in: container)
          let bottom = container.expandedCenterY.map { $0 + glass / 2 } ?? container.topOffset + glass
          #expect(bottom + end <= height - context.safeArea.bottom + 0.01, "\(fixture.name)")
        } else {
          #expect((width - container.expandedWidth) / 2 - end >= LayoutSpec.stretchedRulerWidth, "\(fixture.name)")
        }
      }
    }
  }

  @Test(arguments: [
    (LayoutFixture.iPhone17, .kept), (iPhone14, .kept), (iPhone13Mini, .kept),
    (.iPhoneSE, .tracing), (.duoCover, .tracing), (.duoBook, .tracing), (window(320, 744), .tracing),
    (window(320, 772), .kept), (window(524, 700), nil),
    (.iPhone17ProMax, nil), (.duoInnerPortrait, nil), (.duoInnerLandscape, nil), (.iPadMini, nil),
  ] as [(LayoutFixture, PhotoStop?)])
  func theStripReachesTheAutoTraceLevelsAtTheLastStopAndOnAShortScreenAtBoth(fixture: LayoutFixture, stop: PhotoStop?) throws {
    #expect(try #require(strip(fixture)).stopAtAutoTraceLevels == stop, "\(fixture.name)")
  }

  @Test(arguments: [Edge.bottom, .leading, .trailing, .top])
  func shadowsFallDownOnTheScreenAtEveryEdge(edge: Edge) {
    let layout = PhotoStripLayout(edge: edge)
    let card = layout.onCard(x: 3, y: 14)
    let screen = CGSize(width: card.width, height: card.height)
      .applying(CGAffineTransform(rotationAngle: layout.angle.radians))
    #expect(abs(screen.width - 3) < 0.001 && abs(screen.height - 14) < 0.001)
  }
}
