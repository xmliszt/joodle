//
//  FeatureTipPlacementTests.swift
//  JoodleTests
//

import SwiftUI
import Testing

@testable import Joodle

struct FeatureTipPlacementTests {
  private static let oneLine = CGSize(width: 240, height: 52)

  @Test(arguments: [0.0, 354.0] as [CGFloat])
  func aRulerTipClearsThePhotoStripOrWaitsForRoom(x: CGFloat) throws {
    let ruler = CGRect(x: x, y: 519, width: 48, height: 275)
    var tip = try placement(target: ruler, on: .iPhone17, anchorID: FeatureTipDefinitions.AnchorID.photoZoomRuler)
    #expect(bubbleFrame(tip).maxY == 549)
    for length in [24, 108, 192] as [CGFloat] {
      let strip = CGRect(x: 147, y: 498, width: 108, height: length)
      tip.reservedFrame = strip
      #expect(tip.fits(bubble: Self.oneLine))
      #expect(bubbleFrame(tip).minY == 764)
      #expect(!bubbleFrame(tip).intersects(strip))
    }
    tip.reservedFrame = CGRect(x: 147, y: 498, width: 108, height: 280)
    #expect(!tip.fits(bubble: Self.oneLine))
    tip.reservedFrame = CGRect(x: 147, y: 498, width: 108, height: 192)
    #expect(!tip.fits(bubble: CGSize(width: 240, height: 120)))
  }

  private func placement(
    target: CGRect, on fixture: LayoutFixture, overlay: CGRect? = nil,
    anchorID: String = FeatureTipDefinitions.AnchorID.multiDoodleCarousel
  ) throws -> FeatureTipPlacement {
    FeatureTipPlacement(
      tip: try #require(FeatureTipDefinitions.all.first { $0.anchorID == anchorID }),
      target: target, overlay: overlay ?? CGRect(origin: .zero, size: fixture.size), context: fixture.context)
  }

  private func bubbleFrame(_ placement: FeatureTipPlacement, size: CGSize = oneLine) -> CGRect {
    let center = placement.center(bubble: size)
    return CGRect(
      x: center.x - size.width / 2, y: center.y - size.height / 2, width: size.width, height: size.height)
  }

  @Test(arguments: [
    (LayoutFixture.duoCover, CGRect(x: 20, y: 439, width: 342, height: 160)),
    (.duoSplitViewLeft, CGRect(x: 90, y: 300, width: 70, height: 40)),
  ]) func theBubbleStaysBesideTheSensorBarWithItsBeakOnTheTarget(
    fixture: LayoutFixture, target: CGRect
  ) throws {
    let placement = try placement(target: target, on: fixture)
    let bubble = bubbleFrame(placement)
    let safeArea = fixture.context.safeArea
    #expect(bubble.minX >= safeArea.leading)
    #expect(bubble.maxX <= fixture.size.width - safeArea.trailing)
    #expect(bubble.midX + placement.beakOffsetX(bubble: Self.oneLine) == target.maxX - 26)
  }

  @Test func theBubbleStaysBesideTheSensorBarInASheet() throws {
    let sheet = CGRect(x: 300, y: 60, width: 651, height: 609)
    let target = CGRect(x: 500, y: 140, width: 347, height: 100)
    let placement = try placement(target: target, on: .duoInnerLandscape, overlay: sheet)
    let bubble = bubbleFrame(placement).offsetBy(dx: sheet.minX, dy: sheet.minY)
    #expect(bubble.maxX <= 951 - ScreenHardware.Duo.sensorBarWidth)
    #expect(bubble.minY == target.maxY + 10)
  }

  @Test(arguments: [
    (CGRect(x: 180, y: 140, width: 60, height: 100), 16),
    (CGRect(x: 560, y: 140, width: 60, height: 100), 184),
  ] as [(CGRect, CGFloat)]) func theBubbleStaysInsideASheetThatEndsBeforeTheSensorBar(
    target: CGRect, minX: CGFloat
  ) throws {
    let sheet = CGRect(x: 180, y: 0, width: 440, height: 669)
    #expect(bubbleFrame(try placement(target: target, on: .duoInnerLandscape, overlay: sheet)).minX == minX)
  }

  /// The taller bubble gives up its gap to stay clear of the screen's edge.
  @Test(arguments: [(52, 10), (72, 0)] as [(CGFloat, CGFloat)])
  func aCarouselTipThatFitsBelowTheDoodleLeavesTheDateClearOnTheClosedDuo(height: CGFloat, gap: CGFloat) throws {
    let doodle = CGRect(x: 20, y: 439, width: 342, height: 160)
    let bubble = bubbleFrame(
      try placement(target: doodle, on: .duoCover), size: CGSize(width: 240, height: height))
    #expect(bubble.minY == doodle.maxY + gap)
  }

  @Test func aCarouselTipTooTallForTheRoomBelowGoesAboveOnTheClosedDuo() throws {
    let doodle = CGRect(x: 20, y: 439, width: 342, height: 160)
    let bubble = bubbleFrame(
      try placement(target: doodle, on: .duoCover), size: CGSize(width: 240, height: 90))
    #expect(bubble.maxY == doodle.minY - 10)
  }

  @Test func aTipThatNeedNotClearTheDateGoesWhereThereIsMoreRoomOnTheClosedDuo() throws {
    let target = CGRect(x: 20, y: 439, width: 342, height: 160)
    let placement = try placement(
      target: target, on: .duoCover, anchorID: FeatureTipDefinitions.AnchorID.instagramShare)
    #expect(bubbleFrame(placement).maxY == target.minY - 10)
  }

  @Test func aBubbleBelowKeepsItsGapNearTheBottomOfAPhoneWithoutASensorBar() throws {
    let target = CGRect(x: 20, y: 40, width: 362, height: 780)
    #expect(bubbleFrame(try placement(target: target, on: .iPhone17)).minY == target.maxY + 10)
  }

  @Test func aBubbleFollowsTheOverlayBeforeTheLayoutHasRotated() throws {
    let target = CGRect(x: 1050, y: 60, width: 60, height: 44)
    let rotated = CGRect(origin: .zero, size: LayoutFixture.iPadMini.landscape.size)
    #expect(bubbleFrame(try placement(target: target, on: .iPadMini, overlay: rotated)).maxX == 1133 - 16)
  }

  @Test func theCarouselTipKeepsItsPlaceOnAPhoneWithoutASensorBar() throws {
    let doodle = CGRect(x: 20, y: 560, width: 362, height: 160)
    #expect(bubbleFrame(try placement(target: doodle, on: .iPhone17)) == CGRect(x: 146, y: 498, width: 240, height: 52))
  }
}
