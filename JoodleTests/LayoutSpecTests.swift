//
//  LayoutSpecTests.swift
//  JoodleTests
//
//  Pins the layout system's pure core: how a scene classifies, what hardware
//  facts resolve to for each known screen, and the tokens each class gets.
//

import CoreGraphics
import SwiftUI
import Testing
@testable import Joodle

struct LayoutSpecTests {

  // MARK: - Classification

  @Test func currentPhonesAreThePhoneClass() {
    #expect(LayoutFixture.iPhone17.context.layoutClass == .phone)
    #expect(LayoutFixture.iPhone17ProMax.context.layoutClass == .phone)
  }

  @Test func shortAndNarrowScreensAreCompact() {
    #expect(LayoutFixture.iPhoneSE.context.layoutClass == .compact)
    #expect(LayoutFixture.duoCover.context.layoutClass == .compact)
    #expect(LayoutFixture.splitViewThird.context.layoutClass == .compact)
  }

  @Test func duoInnerDisplayClassifiesByOrientation() {
    #expect(LayoutFixture.duoInnerLandscape.context.layoutClass == .wide)
    #expect(LayoutFixture.duoInnerPortrait.context.layoutClass == .regular)
  }

  @Test func iPadsAreRegularInPortraitBelowElevenInchesAndWideOtherwise() {
    #expect(LayoutFixture.iPadMini.context.layoutClass == .regular)
    #expect(LayoutFixture.iPadMini.landscape.context.layoutClass == .wide)
    #expect(LayoutFixture.iPadPro11.context.layoutClass == .wide)
    #expect(LayoutFixture.iPadPro13.context.layoutClass == .wide)
    #expect(LayoutFixture.iPadPro13.landscape.context.layoutClass == .wide)
  }

  @Test func iPadMiniUsesAResizableStackInPortraitAndFixedColumnsInLandscape() {
    let mini = LayoutFixture.iPadMini
    let portrait = LayoutSpec.resolve(mini.context)
    #expect(portrait.splitAxis == .vertical)
    #expect(portrait.splitIsResizable)
    #expect(portrait.splitSnapPositions == [0.15, 0.5, 1.0])

    let landscape = LayoutSpec.resolve(mini.landscape.context)
    #expect(landscape.splitAxis == .horizontal)
    #expect(!landscape.splitIsResizable)
    #expect(landscape.fixedSplitGridWidth(sharedWidth: 1125, in: mini.landscape.context) == 562.5)
  }

  // MARK: - Hardware: cutout

  @Test func islandDevicesGetACenteredPillFromTheMetricsTable() throws {
    let cutout = LayoutFixture.iPhone17.context.cutout
    let frame = try #require(cutout.dynamicIslandFrame)
    #expect(frame.width == 126)
    #expect(frame.origin.y == 14)  // iPhone 17 row: 3pt lower than baseline
    #expect(abs(frame.midX - 402 / 2) < 0.001)
  }

  @Test func unknownIslandModelsFallBackToBaselineMetrics() {
    let snapshot = ScreenHardware.Snapshot(
      modelName: "iPhone 99", idiom: .phone, reportedCornerRadius: 55, dynamicIslandOverride: nil,
      screenSize: CGSize(width: 400, height: 870))
    let cutout = ScreenHardware.cutout(topSafeAreaInset: 59, sceneWidth: 400, snapshot: snapshot)
    #expect(cutout.dynamicIslandFrame?.origin.y == 11)
  }

  @Test func notchAndFlatDevicesHaveNoIsland() {
    let snapshot = LayoutFixture.iPhoneSE.hardware
    #expect(ScreenHardware.cutout(topSafeAreaInset: 47, sceneWidth: 390, snapshot: snapshot) == .notch)
    #expect(LayoutFixture.iPhoneSE.context.cutout == .none)
  }

  @Test func duoCoverHasACameraHoleAndTheInnerDisplayNothing() {
    #expect(LayoutFixture.duoCover.context.cutout == .cameraHole(ScreenHardware.Duo.coverCameraHole))
    #expect(LayoutFixture.duoInnerLandscape.context.cutout == .none)
    #expect(LayoutFixture.duoInnerPortrait.context.cutout == .none)
  }

  @Test func debugOverrideWinsOverTheTable() {
    var snapshot = LayoutFixture.iPhoneSE.hardware
    let override = CGRect(x: 100, y: 12, width: 90, height: 36)
    snapshot.dynamicIslandOverride = override
    let cutout = ScreenHardware.cutout(topSafeAreaInset: 20, sceneWidth: 375, snapshot: snapshot)
    #expect(cutout == .dynamicIsland(override))
  }

  // MARK: - Hardware: corner radii

  @Test func reportedRadiusIsUsedSymmetrically() {
    let radii = LayoutFixture.iPhone17.context.cornerRadii
    #expect(radii == RectangleCornerRadii(uniform: 62))
    #expect(LayoutFixture.iPhone17.context.displayCornerRadius == 62)
  }

  @Test func flatPhonesAreFlooredToTheDesignRadius() {
    #expect(LayoutFixture.iPhoneSE.context.cornerRadii == RectangleCornerRadii(uniform: 30))
  }

  @Test func iPadsWithoutAReportedRadiusUseThePadFallback() {
    #expect(LayoutFixture.splitViewThird.context.cornerRadii == RectangleCornerRadii(uniform: 18))
  }

  @Test func duoCoverDisplayHasNearlySquareHingeSideCorners() {
    let radii = LayoutFixture.duoCover.context.cornerRadii
    #expect(radii.topLeading == 8)
    #expect(radii.bottomLeading == 8)
    #expect(radii.topTrailing == 59)
    #expect(radii.bottomTrailing == 59)
    #expect(LayoutFixture.duoCover.context.displayCornerRadius == 59)
  }

  @Test func duoInnerDisplayIsUniformInBothOrientations() {
    #expect(LayoutFixture.duoInnerLandscape.context.cornerRadii == RectangleCornerRadii(uniform: 55))
    #expect(LayoutFixture.duoInnerPortrait.context.cornerRadii == RectangleCornerRadii(uniform: 55))
  }

  @Test func safeRegionCornersMirrorAcrossASensorBar() {
    let cover = LayoutFixture.duoCover.context
    #expect(cover.safeRegionCornerRadii == RectangleCornerRadii(uniform: 8))
    // No side insets: nothing changes.
    let phone = LayoutFixture.iPhone17.context
    #expect(phone.safeRegionCornerRadii == phone.cornerRadii)
  }

  @Test func duoCoverPanelsAreSquarishOnBothSides() {
    let context = LayoutFixture.duoCover.context
    let radii = LayoutSpec.resolve(context).splitPanelCornerRadii(in: context)
    #expect(radii == RectangleCornerRadii(uniform: 3))
  }

  @Test func onlyTheDuoSensorBarTakesTheControls() {
    for fixture in [LayoutFixture.duoCover, .duoInnerLandscape] {
      #expect(LayoutSpec.resolve(fixture.context).sensorBarEdge == .trailing, "\(fixture.name)")
    }
    for fixture in [LayoutFixture.iPhone17, .iPhoneSE, .iPadPro11, .iPadMini, .duoInnerPortrait] {
      #expect(!LayoutSpec.resolve(fixture.context).controlsInSensorBar, "\(fixture.name)")
    }
  }

  @Test func theZoomRulersEndAtTheSensorBar() {
    #expect(LayoutSpec.resolve(LayoutFixture.duoCover.context).edgeControlUnsafeEdges == .vertical)
    #expect(LayoutSpec.resolve(LayoutFixture.iPhone17.context).edgeControlUnsafeEdges == .all)
  }

  @Test func theZoomRulerStartsBelowTheCanvasOnTheDuoCover() {
    let context = LayoutFixture.duoCover.context
    let spec = LayoutSpec.resolve(context)
    let container = spec.canvasContainer(in: context)
    let canvasBottom = container.topOffset + container.topContentInset + spec.canvasDisplaySide(in: container)
    #expect(context.size.height - spec.edgeControlBottomInset - CameraZoomSlider.tabHeight > canvasBottom)
  }

  @Test func rulersOnAShortPhoneFitUnderTheRing() {
    let spec = LayoutSpec.resolve(LayoutFixture.iPhoneSE.context)
    #expect(spec.photoRulers(sceneHeight: 667, ringBottom: 475) == .init(height: 186, bottomInset: 1))
    #expect(spec.photoRulers(sceneHeight: 667, ringBottom: 553) == .init(height: 108, bottomInset: 1))
    #expect(spec.photoRulers(sceneHeight: 667, ringBottom: 24) == .init(bottomInset: 80))
  }

  @Test func theAutoTraceButtonMovesDownWithAShortRuler() {
    let usual = LayoutSpec.RulerPlacement(bottomInset: 80)
    #expect(usual.autoTraceY(in: 667, inset: 80) == 587)
    let short = LayoutSpec.RulerPlacement(height: 108, bottomInset: 1)
    #expect(short.autoTraceY(in: 667, inset: 80) == 638)
  }

  @Test func rulersStayWhereTheyAreInAWindowWithoutRoomUnderTheRing() {
    let spec = LayoutSpec.resolve(LayoutFixture.iPhoneSE.context)
    #expect(spec.photoRulers(sceneHeight: 486, ringBottom: 470) == .init(bottomInset: 80))
  }

  @Test func aRulerUnderTheRingOfATallNarrowWindowIsNotLongerThanUsual() {
    let spec = LayoutSpec.resolve(LayoutFixture.iPhoneSE.context)
    #expect(spec.photoRulers(sceneHeight: 800, ringBottom: 490) == .init(bottomInset: 1))
  }

  @Test(arguments: [LayoutFixture.iPhone17, .duoCover, .iPadPro11])
  func otherRulersStayWhereTheyAreWhenAPromptPushesTheRingDown(fixture: LayoutFixture) {
    let spec = LayoutSpec.resolve(fixture.context)
    let height = fixture.size.height
    #expect(spec.photoRulers(sceneHeight: height, ringBottom: height - 120)
      == .init(bottomInset: spec.edgeControlBottomInset), "\(fixture.name)")
  }

  @Test func insetRadiiNeverGoNegative() {
    let radii = RectangleCornerRadii(topLeading: 8, bottomLeading: 8, bottomTrailing: 59, topTrailing: 59)
      .inset(by: 14)
    #expect(radii.topLeading == 0)
    #expect(radii.topTrailing == 45)
  }

  // MARK: - Tokens

  @Test func phoneAndCompactKeepTheShippedLayout() {
    for fixture in [LayoutFixture.iPhone17, .iPhone17ProMax, .iPhoneSE, .duoCover, .splitViewThird] {
      let spec = LayoutSpec.resolve(fixture.context)
      // The Duo cover alone moves its controls into the sensor bar, and its first row and zoom ruler down.
      // The other short screens fit the photo's rulers under the rotation ring.
      var expected = LayoutSpec()
      expected.photoRulersFitUnderRing = [.iPhoneSE, .splitViewThird].contains(fixture)
      expected.makesRoomForPhotoStrip = fixture == .splitViewThird
      if fixture == .duoCover {
        expected.sensorBarEdge = .trailing
        expected.gridTopPadding = 62
        expected.edgeControlBottomInset = 8
      }
      #expect(spec == expected, "\(fixture.name)")
      #expect(spec.splitAxis == .vertical, "\(fixture.name)")
      #expect(spec.splitSnapPositions == [0.15, 0.5, 1.0], "\(fixture.name)")
      #expect(spec.splitIsResizable, "\(fixture.name)")
      #expect(spec.gridMaxWidth == 0, "\(fixture.name)")
      #expect(spec.canvasContainerMaxWidth == 0, "\(fixture.name)")
    }
  }

  @Test func theLeftAppInSplitViewKeepsItsControlsOnTheLeft() {
    // Coming from the right, the window can still have the bar's inset there.
    for trailing in [0, ScreenHardware.Duo.sensorBarWidth] {
      var fixture = LayoutFixture.duoSplitViewLeft
      fixture.safeArea.trailing = trailing
      #expect(fixture.context.safeArea.leading == ScreenHardware.Duo.sensorBarWidth, "trailing \(trailing)")
      #expect(fixture.context.safeArea.trailing == 0, "trailing \(trailing)")
      #expect(LayoutSpec.resolve(fixture.context).sensorBarEdge == .leading, "trailing \(trailing)")
    }
  }

  @Test func appsInSplitViewHaveNoCameraHoleCoverCornersOrFold() {
    let context = LayoutFixture.duoSplitViewRight.context
    #expect(context.cutout == .none)
    #expect(context.cornerRadii == RectangleCornerRadii(uniform: 55))
    #expect(context.hinge == nil)
  }

  @Test func theLeftAppInSplitViewHasItsBarOnTheLeft() {
    // Coming from the right, the safe area can still have the bar of that side.
    let bar = LayoutSpec.sensorBarFrame(
      in: CGRect(x: 0, y: 0, width: 469, height: 669),
      safeArea: UIEdgeInsets(top: 0, left: 0, bottom: 34, right: ScreenHardware.Duo.sensorBarWidth),
      verticalBarEdge: .leading)
    #expect(bar == CGRect(x: 0, y: 0, width: ScreenHardware.Duo.sensorBarWidth, height: 669))
  }

  @Test func regularStaysStackedButCapsTheGridAndContainer() {
    let spec = LayoutSpec.resolve(LayoutFixture.duoInnerPortrait.context)
    #expect(spec.splitAxis == .vertical)
    #expect(spec.gridMaxWidth == 520)
    #expect(spec.canvasContainerMaxWidth == 480)
    let iPad = LayoutSpec.resolve(LayoutFixture.iPadMini.context)
    #expect(iPad.splitAxis == spec.splitAxis)
    #expect(iPad.gridMaxWidth == spec.gridMaxWidth)
  }

  @Test func wideSplitsSideBySideInFixedColumns() {
    let spec = LayoutSpec.resolve(LayoutFixture.duoInnerLandscape.context)
    #expect(spec.splitAxis == .horizontal)
    #expect(!spec.splitIsResizable)
    #expect(spec.gridMaxWidth == 520)
    let iPad = LayoutSpec.resolve(LayoutFixture.iPadPro13.landscape.context)
    #expect(iPad.splitAxis == .horizontal)
    #expect(!iPad.splitIsResizable)
  }

  @Test func theDuoFoldDividesTheFixedColumns() {
    let context = LayoutFixture.duoInnerLandscape.context
    #expect(context.hinge == DisplayHinge(axis: .vertical, position: 475.5, posture: .flat))
    let spec = LayoutSpec.resolve(context)
    let sharedWidth = 951 - 84 - spec.splitHandleThickness
    let gridWidth = spec.fixedSplitGridWidth(sharedWidth: sharedWidth, in: context)
    #expect(gridWidth + spec.splitHandleThickness / 2 == 475.5)
  }

  @Test func withoutAHingeTheFixedColumnsUseTheDefaultPosition() {
    let context = LayoutFixture.iPadPro13.landscape.context
    #expect(context.hinge == nil)
    #expect(LayoutFixture.duoCover.context.hinge == nil)
    #expect(LayoutFixture.duoInnerPortrait.context.hinge?.axis == .horizontal)
    let spec = LayoutSpec.resolve(context)
    #expect(spec.fixedSplitGridWidth(sharedWidth: 1000, in: context) == 500)
  }

  @Test func phonesKeepTheStockCanvas() {
    let spec = LayoutSpec.resolve(LayoutFixture.iPhone17.context)
    #expect(spec.canvasDisplaySide(containerWidth: 374) == CANVAS_SIZE)
    #expect(spec.canvasDisplaySide(containerWidth: 900) == CANVAS_SIZE)
  }

  @Test func wideShapesGetALargerCanvas() {
    let context = LayoutFixture.duoInnerLandscape.context
    let spec = LayoutSpec.resolve(context)
    #expect(spec.canvasDisplaySide(containerWidth: 480) == 448)
    #expect(spec.canvasDisplaySide(containerWidth: 300) == 268)
    #expect(spec.canvasDisplaySide(containerWidth: 420) == 388)
    #expect(spec.canvasDisplaySide(containerWidth: 100) == 68)
  }

  @Test func theSplitViewThirdFitsTheEditorAndFirstRunCanvases() {
    let context = LayoutFixture.splitViewThird.context
    let spec = LayoutSpec.resolve(context)
    let container = spec.canvasContainer(in: context)
    #expect(container.expandedWidth == 300)
    #expect(spec.canvasDisplaySide(in: container) == 284)
    #expect(spec.onboardingCanvasSide(in: CGSize(width: 320, height: 1089), horizontalPadding: 24) == 272)
  }

  @Test func aShortIPadWindowLimitsCanvasHeightWithoutNarrowingTheEditor() {
    var context = LayoutFixture.splitViewThird.context
    context.size = CGSize(width: 500, height: 380)
    let spec = LayoutSpec.resolve(context)
    let container = spec.canvasContainer(in: context)
    #expect(container.expandedWidth == 480)
    #expect(spec.canvasDisplaySide(in: container) == 236)
    #expect(spec.canvasBottomInset(in: container) == 16)
    #expect(spec.onboardingCanvasSide(in: CGSize(width: 500, height: 336), horizontalPadding: 24) == 106)
  }

  @Test func aShortWideIPadWindowKeepsRoomForTheEditorToolbar() {
    var context = LayoutFixture.iPadPro11.context
    context.size.height = 400
    let spec = LayoutSpec.resolve(context)
    let container = spec.canvasContainer(in: context)
    #expect(container.expandedWidth == 300)
    #expect(container.expandedCenterY == 164)
    #expect(spec.canvasDisplaySide(in: container) == 92)
    #expect(spec.canvasBottomInset(in: container) == 16)
  }

  @Test func iPhoneCanvasesFitTheirWidthAndKeepTheStockSizeWhereItFits() {
    let se = LayoutFixture.iPhoneSE.context
    let seSpec = LayoutSpec.resolve(se)
    #expect(seSpec.canvasDisplaySide(in: seSpec.canvasContainer(in: se)) == 339)
    #expect(seSpec.onboardingCanvasSide(in: CGSize(width: 375, height: 647), horizontalPadding: 24) == 327)

    let phone = LayoutFixture.iPhone17.context
    let phoneSpec = LayoutSpec.resolve(phone)
    #expect(phoneSpec.canvasDisplaySide(in: phoneSpec.canvasContainer(in: phone)) == CANVAS_SIZE)
    #expect(phoneSpec.onboardingCanvasSide(in: CGSize(width: 402, height: 781), horizontalPadding: 24) == CANVAS_SIZE)
  }

  @Test func calendarRowsCoverEveryDay() {
    let columns = CalendarGridHelper.columns
    #expect(columns == 7)
    for (year, count) in [(2026, 365), (2028, 366)] {
      let rows = CalendarGridHelper.totalRows(forItemCount: count, columns: columns, year: year)
      for index in 0..<count {
        let position = CalendarGridHelper.gridPosition(forItemIndex: index, columns: columns, year: year)
        #expect(position.row < rows)
        #expect(CalendarGridHelper.itemIndex(
          forRow: position.row, col: position.col, columns: columns, year: year
        ) == index)
      }
    }
  }

  // MARK: - Motion

  @Test func everyClassSharesTheDefaultTransitionSpring() {
    for fixture in LayoutFixture.all {
      let spec = LayoutSpec.resolve(fixture.context)
      #expect(spec.transitionResponse == 0.36, "\(fixture.name)")
      #expect(spec.transitionDampingFraction == 0.8, "\(fixture.name)")
    }
  }

  // MARK: - Grid padding cap

  @Test func gridPaddingIsUncappedOnPhones() {
    let spec = LayoutSpec.resolve(LayoutFixture.iPhone17.context)
    #expect(spec.gridHorizontalPadding(forContainerWidth: 402) == 40)
    #expect(spec.gridHorizontalPadding(forContainerWidth: 951) == 40)
  }

  @Test func gridPaddingGrowsToHoldTheCap() {
    let spec = LayoutSpec.resolve(LayoutFixture.duoInnerPortrait.context)
    #expect(spec.gridHorizontalPadding(forContainerWidth: 669) == 74.5)  // (669 - 520) / 2
    // A narrow column keeps the plain padding rather than going below it.
    #expect(spec.gridHorizontalPadding(forContainerWidth: 475) == 40)
  }

  // MARK: - Floating canvas container

  @Test func islandDeviceContainerHugsTheCutout() {
    let context = LayoutFixture.iPhone17.context
    let metrics = LayoutSpec.resolve(context).canvasContainer(in: context)
    #expect(metrics.horizontalInset == 14)
    #expect(metrics.topOffset == 14)
    #expect(metrics.topContentInset == 36.67)
    #expect(metrics.collapsedSize == CGSize(width: 126, height: 36.67))
    #expect(metrics.expandedWidth == 374)  // 402 - 2 × 14
    #expect(metrics.cornerRadii == RectangleCornerRadii(uniform: 48))  // 62 - 14
    #expect(metrics.contentCornerRadius == 40)  // 48 - 8
  }

  @Test func flatDeviceContainerSitsBelowTheStatusBar() {
    let context = LayoutFixture.iPhoneSE.context
    let metrics = LayoutSpec.resolve(context).canvasContainer(in: context)
    #expect(metrics.horizontalInset == 10)
    #expect(metrics.topOffset == 20)
    #expect(metrics.topContentInset == 0)
    #expect(metrics.collapsedSize == .zero)
    #expect(metrics.expandedWidth == 355)  // 375 - 2 × 10
    #expect(metrics.contentCornerRadius == 12)  // 30 - 10 - 8
  }

  @Test func duoCoverContainerHidesInTheCameraHoleAndExpandsInTheSafeRegion() {
    let context = LayoutFixture.duoCover.context
    let metrics = LayoutSpec.resolve(context).canvasContainer(in: context)
    // No island: the plain 10pt inset. Both sides echo the 8pt hinge corner
    // (the trailing edge stops at the sensor bar, not the screen corner) and
    // the container's floor keeps it from going square.
    #expect(metrics.horizontalInset == 10)
    #expect(metrics.cornerRadii == RectangleCornerRadii(uniform: 16))
    #expect(metrics.collapsedFrame == ScreenHardware.Duo.coverCameraHole)
    #expect(metrics.collapsedSize == CGSize(width: 43, height: 43))
    #expect(metrics.topContentInset == 0)
    // Status bar lives in the sensor bar, so the top inset is 0: seat the
    // container 10pt down rather than flush with the edge.
    #expect(metrics.topOffset == 10)
    // Expanded, it spans the region left of the 84pt sensor bar.
    #expect(metrics.expandedWidth == 362)  // 466 - 84 - 2 × 10
    #expect(metrics.expandedCenterX == 191)  // (466 - 84) / 2
  }

  @Test func islandDevicesCollapseIntoTheIslandFrame() {
    let context = LayoutFixture.iPhone17.context
    let metrics = LayoutSpec.resolve(context).canvasContainer(in: context)
    #expect(metrics.collapsedFrame == context.cutout.dynamicIslandFrame)
    #expect(metrics.expandedCenterX == 201)
  }

  @Test func iPadOpensTheCanvasLargeOverTheMiddleInEitherClass() {
    #expect(LayoutSpec.resolve(LayoutFixture.iPadMini.context).canvasPlacement == .centered)
    let context = LayoutFixture.iPadPro11.context
    let spec = LayoutSpec.resolve(context)
    #expect(spec.canvasPlacement == .centered)
    let panel = CGRect(x: 421, y: 0, width: 413, height: 1210)
    let metrics = spec.canvasContainer(in: context, dockedTo: panel)
    #expect(metrics.expandedWidth == 666)  // 834 - 2 × 84: the width decides
    #expect(metrics.horizontalInset == 84)
    #expect(metrics.expandedCenterX == 417)
    #expect(metrics.topOffset == 186)  // 569 - (666 + 100) / 2
    // Centered between 32 + 36 and 1210 - 20 - 120, above the shutter.
    #expect(metrics.collapsedFrame == CGRect(x: 417, y: 569, width: 0, height: 0))
  }

  @Test func flatDuoOpensTheCanvasLargeOverTheMiddle() {
    let context = LayoutFixture.duoInnerLandscape.context
    let spec = LayoutSpec.resolve(context)
    #expect(spec.canvasPlacement == .centered)
    let panel = CGRect(x: 479.5, y: 0, width: 387.5, height: 669)
    let metrics = spec.canvasContainer(in: context, dockedTo: panel)
    #expect(metrics.expandedWidth == 511)  // 669 - 34 bottom - 2 × 12 - 100 chrome: the height decides
    #expect(metrics.expandedCenterX == 475.5)  // on the fold
    #expect(metrics.topOffset == 12)  // 317.5 - (511 + 100) / 2
    #expect(metrics.collapsedFrame == CGRect(x: 475.5, y: 317.5, width: 0, height: 0))
  }

  @Test func threePromptLinesLeaveRoomForTheRingAboveTheOpenDuosCanvas() {
    let context = LayoutFixture.duoInnerLandscape.context
    let spec = LayoutSpec.resolve(context)
    let metrics = spec.canvasContainer(in: context)
    let side = spec.canvasDisplaySide(in: metrics), bottom = spec.canvasBottomInset(in: metrics)
    #expect(side == 469 && bottom == 16)
    #expect(317.5 - (24 + side + bottom + 78) / 2 == PhotoRotationDial.defaultBandWidth)
  }

  @Test func bookFoldedDuoDocksInTheEntryPanelWithTighterPadding() {
    let context = LayoutFixture.duoBook.context
    let spec = LayoutSpec.resolve(context)
    #expect(spec.canvasPlacement == .entryPanel)
    let panel = CGRect(x: 479.5, y: 0, width: 387.5, height: 669)
    let metrics = spec.canvasContainer(in: context, dockedTo: panel)
    #expect(metrics.expandedWidth == 375.5)  // 387.5 - 2 × 6
    #expect(metrics.expandedCenterX == panel.midX)
    #expect(metrics.topOffset == 6)
    // Seam corners are 28; the container sits 6 inside → 22.
    #expect(metrics.cornerRadii == RectangleCornerRadii(uniform: 22))
  }

  @Test func tabletopDuoOpensTheCanvasBelowTheFold() {
    let context = LayoutFixture.duoTabletop.context
    let spec = LayoutSpec.resolve(context)
    #expect(spec.canvasPlacement == .belowFold)
    let metrics = spec.canvasContainer(in: context)
    #expect(metrics.topOffset == 475.5 + 12)
    #expect(metrics.expandedWidth == 317.5)  // 475.5 - 34 bottom - 2 × 12 - 100 chrome
    #expect(metrics.expandedCenterX == 334.5)
    #expect(LayoutSpec.resolve(LayoutFixture.duoInnerPortrait.context).canvasPlacement == .top)
  }

  @Test func dockedContainerNeverOutgrowsItsColumnHeight() {
    let context = LayoutFixture.duoInnerLandscape.context
    let spec = LayoutSpec.resolve(context)
    // A wide column on a short display: the square canvas plus chrome must fit.
    let panel = CGRect(x: 300, y: 0, width: 651, height: 669)
    let metrics = spec.canvasContainer(in: context, dockedTo: panel)
    #expect(metrics.expandedWidth == 511)  // 669 - 34 - 24 - 100
  }

  @Test func stackedSplitIgnoresTheDockFrame() {
    let context = LayoutFixture.iPhone17.context
    let spec = LayoutSpec.resolve(context)
    let panel = CGRect(x: 0, y: 437, width: 402, height: 437)
    #expect(spec.canvasContainer(in: context, dockedTo: panel) == spec.canvasContainer(in: context))
  }

  @Test func capWiderThanTheSceneIsIgnored() {
    var spec = LayoutSpec.resolve(LayoutFixture.iPhone17.context)
    spec.canvasContainerMaxWidth = 900
    let metrics = spec.canvasContainer(in: LayoutFixture.iPhone17.context)
    #expect(metrics.expandedWidth == 374)
    #expect(metrics.horizontalInset == 14)
  }
}
