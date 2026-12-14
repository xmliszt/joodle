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
    #expect(LayoutPreset.iPhone17.context.layoutClass == .phone)
    #expect(LayoutPreset.iPhone17ProMax.context.layoutClass == .phone)
  }

  @Test func shortAndNarrowScreensAreCompact() {
    #expect(LayoutPreset.iPhoneSE.context.layoutClass == .compact)
    #expect(LayoutPreset.duoCover.context.layoutClass == .compact)
    #expect(LayoutPreset.splitViewThird.context.layoutClass == .compact)
  }

  @Test func duoInnerDisplayClassifiesByOrientation() {
    #expect(LayoutPreset.duoInnerLandscape.context.layoutClass == .wide)
    #expect(LayoutPreset.duoInnerPortrait.context.layoutClass == .regular)
  }

  @Test func iPadsAreRegularInPortraitBelowElevenInchesAndWideOtherwise() {
    #expect(LayoutPreset.iPadMini.context.layoutClass == .regular)
    #expect(LayoutPreset.iPadMini.rotated().context.layoutClass == .wide)
    #expect(LayoutPreset.iPadPro11.context.layoutClass == .wide)
    #expect(LayoutPreset.iPadPro13.context.layoutClass == .wide)
    #expect(LayoutPreset.iPadPro13.rotated().context.layoutClass == .wide)
  }

  @Test func iPadPresetsRotateAndReturnToTheirPortraitGeometry() {
    for portrait in [LayoutPreset.iPadMini, .iPadPro11, .iPadPro13] {
      let landscape = portrait.rotated()
      #expect(landscape.size == CGSize(width: portrait.size.height, height: portrait.size.width))
      #expect(landscape.safeArea == portrait.safeArea)
      #expect(landscape.rotated() == portrait)
      #expect(!landscape.verified)
    }
  }

  @Test func aCompactIPadStillHidesTheMinimizedYearMode() {
    #expect(!LayoutPreset.splitViewThird.context.supportsYearMode)
    #expect(LayoutPreset.iPhoneSE.context.supportsYearMode)
  }

  // MARK: - Hardware: cutout

  @Test func islandDevicesGetACenteredPillFromTheMetricsTable() throws {
    let cutout = LayoutPreset.iPhone17.context.cutout
    let frame = try #require(cutout.dynamicIslandFrame)
    #expect(frame.width == 126)
    #expect(frame.origin.y == 14)  // iPhone 17 row: 3pt lower than baseline
    #expect(abs(frame.midX - 402 / 2) < 0.001)
  }

  @Test func unknownIslandModelsFallBackToBaselineMetrics() {
    let snapshot = ScreenHardware.Snapshot(
      modelName: "iPhone 99", idiom: .phone, reportedCornerRadius: 55, dynamicIslandOverride: nil)
    let cutout = ScreenHardware.cutout(topSafeAreaInset: 59, sceneWidth: 400, snapshot: snapshot)
    #expect(cutout.dynamicIslandFrame?.origin.y == 11)
  }

  @Test func notchAndFlatDevicesHaveNoIsland() {
    let snapshot = LayoutPreset.iPhoneSE.hardware
    #expect(ScreenHardware.cutout(topSafeAreaInset: 47, sceneWidth: 390, snapshot: snapshot) == .notch)
    #expect(LayoutPreset.iPhoneSE.context.cutout == .none)
  }

  @Test func duoCoverHasACameraHoleAndTheInnerDisplayNothing() {
    #expect(LayoutPreset.duoCover.context.cutout == .cameraHole(ScreenHardware.Duo.coverCameraHole))
    #expect(LayoutPreset.duoInnerLandscape.context.cutout == .none)
    #expect(LayoutPreset.duoInnerPortrait.context.cutout == .none)
  }

  @Test func debugOverrideWinsOverTheTable() {
    var snapshot = LayoutPreset.iPhoneSE.hardware
    let override = CGRect(x: 100, y: 12, width: 90, height: 36)
    snapshot.dynamicIslandOverride = override
    let cutout = ScreenHardware.cutout(topSafeAreaInset: 20, sceneWidth: 375, snapshot: snapshot)
    #expect(cutout == .dynamicIsland(override))
  }

  // MARK: - Hardware: corner radii

  @Test func reportedRadiusIsUsedSymmetrically() {
    let radii = LayoutPreset.iPhone17.context.cornerRadii
    #expect(radii == RectangleCornerRadii(uniform: 62))
    #expect(LayoutPreset.iPhone17.context.displayCornerRadius == 62)
  }

  @Test func flatPhonesAreFlooredToTheDesignRadius() {
    #expect(LayoutPreset.iPhoneSE.context.cornerRadii == RectangleCornerRadii(uniform: 30))
  }

  @Test func iPadsWithoutAReportedRadiusUseThePadFallback() {
    #expect(LayoutPreset.splitViewThird.context.cornerRadii == RectangleCornerRadii(uniform: 18))
  }

  @Test func duoCoverDisplayHasNearlySquareHingeSideCorners() {
    let radii = LayoutPreset.duoCover.context.cornerRadii
    #expect(radii.topLeading == 8)
    #expect(radii.bottomLeading == 8)
    #expect(radii.topTrailing == 59)
    #expect(radii.bottomTrailing == 59)
    #expect(LayoutPreset.duoCover.context.displayCornerRadius == 59)
  }

  @Test func duoInnerDisplayIsUniformInBothOrientations() {
    #expect(LayoutPreset.duoInnerLandscape.context.cornerRadii == RectangleCornerRadii(uniform: 55))
    #expect(LayoutPreset.duoInnerPortrait.context.cornerRadii == RectangleCornerRadii(uniform: 55))
  }

  @Test func safeRegionCornersMirrorAcrossASensorBar() {
    let cover = LayoutPreset.duoCover.context
    #expect(cover.safeRegionCornerRadii == RectangleCornerRadii(uniform: 8))
    // No side insets: nothing changes.
    let phone = LayoutPreset.iPhone17.context
    #expect(phone.safeRegionCornerRadii == phone.cornerRadii)
  }

  @Test func duoCoverPanelsAreSquarishOnBothSides() {
    let context = LayoutPreset.duoCover.context
    let radii = LayoutSpec.resolve(context).splitPanelCornerRadii(in: context)
    #expect(radii == RectangleCornerRadii(uniform: 3))
  }

  @Test func onlyTheDuoSensorBarTakesTheControls() {
    // Both Duo displays carry the trailing sensor bar; nothing else does.
    #expect(LayoutSpec.resolve(LayoutPreset.duoCover.context).controlsInSensorBar)
    #expect(LayoutSpec.resolve(LayoutPreset.duoInnerLandscape.context).controlsInSensorBar)
    for preset in [LayoutPreset.iPhone17, .iPhoneSE, .iPadPro11, .iPadMini, .duoInnerPortrait] {
      #expect(!LayoutSpec.resolve(preset.context).controlsInSensorBar, "\(preset.name)")
    }
  }

  @Test func insetRadiiNeverGoNegative() {
    let radii = RectangleCornerRadii(topLeading: 8, bottomLeading: 8, bottomTrailing: 59, topTrailing: 59)
      .inset(by: 14)
    #expect(radii.topLeading == 0)
    #expect(radii.topTrailing == 45)
  }

  // MARK: - Tokens

  @Test func phoneAndCompactKeepTheShippedLayout() {
    for preset in [LayoutPreset.iPhone17, .iPhone17ProMax, .iPhoneSE, .duoCover, .splitViewThird] {
      let spec = LayoutSpec.resolve(preset.context)
      // The Duo cover alone moves its controls into the sensor bar.
      var expected = LayoutSpec()
      expected.controlsInSensorBar = preset == .duoCover
      #expect(spec == expected, "\(preset.name)")
      #expect(spec.splitAxis == .vertical, "\(preset.name)")
      #expect(spec.splitSnapPositions == [0.15, 0.5, 1.0], "\(preset.name)")
      #expect(spec.splitIsResizable, "\(preset.name)")
      #expect(spec.gridMaxWidth == 0, "\(preset.name)")
      #expect(spec.canvasContainerMaxWidth == 0, "\(preset.name)")
    }
  }

  @Test func regularStaysStackedButCapsTheGridAndContainer() {
    let spec = LayoutSpec.resolve(LayoutPreset.duoInnerPortrait.context)
    #expect(spec.splitAxis == .vertical)
    #expect(spec.gridMaxWidth == 520)
    #expect(spec.canvasContainerMaxWidth == 480)
    let iPad = LayoutSpec.resolve(LayoutPreset.iPadMini.context)
    #expect(iPad.splitAxis == spec.splitAxis)
    #expect(iPad.gridMaxWidth == spec.gridMaxWidth)
  }

  @Test func wideSplitsSideBySideInFixedColumns() {
    let spec = LayoutSpec.resolve(LayoutPreset.duoInnerLandscape.context)
    #expect(spec.splitAxis == .horizontal)
    #expect(!spec.splitIsResizable)
    #expect(spec.gridMaxWidth == 520)
    let iPad = LayoutSpec.resolve(LayoutPreset.iPadPro13.rotated().context)
    #expect(iPad.splitAxis == .horizontal)
    #expect(!iPad.splitIsResizable)
  }

  @Test func theDuoFoldDividesTheFixedColumns() {
    let context = LayoutPreset.duoInnerLandscape.context
    #expect(context.hinge == DisplayHinge(axis: .vertical, position: 475.5, posture: .flat))
    let spec = LayoutSpec.resolve(context)
    let sharedWidth = 951 - 84 - spec.splitHandleThickness
    let gridWidth = spec.fixedSplitGridWidth(sharedWidth: sharedWidth, in: context)
    #expect(gridWidth + spec.splitHandleThickness / 2 == 475.5)
  }

  @Test func withoutAHingeTheFixedColumnsUseTheDefaultPosition() {
    let context = LayoutPreset.iPadPro13.rotated().context
    #expect(context.hinge == nil)
    #expect(LayoutPreset.duoCover.context.hinge == nil)
    #expect(LayoutPreset.duoInnerPortrait.context.hinge?.axis == .horizontal)
    let spec = LayoutSpec.resolve(context)
    #expect(spec.fixedSplitGridWidth(sharedWidth: 1000, in: context) == 500)
  }

  @Test func splitAxisValueMirrorsTheAxis() {
    var spec = LayoutSpec()
    #expect(spec.splitAxisValue == 0)
    spec.splitAxisValue = 1
    #expect(spec.splitAxis == .horizontal)
    spec.splitAxisValue = 0
    #expect(spec.splitAxis == .vertical)
  }

  // MARK: - Columns and canvas display side

  @Test func phonesKeepSixteenYearColumnsAndTheStockCanvas() {
    let spec = LayoutSpec.resolve(LayoutPreset.iPhone17.context)
    #expect(spec.columns(for: .now) == 7)
    #expect(spec.columns(for: .year) == 16)
    #expect(spec.canvasDisplaySide(containerWidth: 374) == CANVAS_SIZE)
    #expect(spec.canvasDisplaySide(containerWidth: 900) == CANVAS_SIZE)
  }

  @Test func wideShapesGetMoreYearColumnsAndALargerCanvas() {
    let context = LayoutPreset.duoInnerLandscape.context
    let spec = LayoutSpec.resolve(context)
    #expect(spec.columns(for: .now) == 7)  // a week is a week
    #expect(spec.columns(for: .year) == 24)
    #expect(spec.canvasDisplaySide(containerWidth: 480) == 448)
    #expect(spec.canvasDisplaySide(containerWidth: 300) == 268)
    #expect(spec.canvasDisplaySide(containerWidth: 420) == 388)
    #expect(spec.canvasDisplaySide(containerWidth: 100) == 68)
  }

  @Test func theSplitViewThirdFitsTheEditorAndFirstRunCanvases() {
    let context = LayoutPreset.splitViewThird.context
    let spec = LayoutSpec.resolve(context)
    let container = spec.canvasContainer(in: context)
    #expect(container.expandedWidth == 300)
    #expect(spec.canvasDisplaySide(in: container) == 284)
    #expect(spec.onboardingCanvasSide(in: CGSize(width: 320, height: 1089), horizontalPadding: 24) == 272)
  }

  @Test func aShortIPadWindowLimitsCanvasHeightWithoutNarrowingTheEditor() {
    var context = LayoutPreset.splitViewThird.context
    context.size = CGSize(width: 500, height: 380)
    let spec = LayoutSpec.resolve(context)
    let container = spec.canvasContainer(in: context)
    #expect(container.expandedWidth == 480)
    #expect(spec.canvasDisplaySide(in: container) == 236)
    #expect(spec.canvasBottomInset(in: container) == 16)
    #expect(spec.onboardingCanvasSide(in: CGSize(width: 500, height: 336), horizontalPadding: 24) == 106)
  }

  @Test func aShortWideIPadWindowKeepsRoomForTheEditorToolbar() {
    var context = LayoutPreset.iPadPro11.context
    context.size.height = 400
    let spec = LayoutSpec.resolve(context)
    let container = spec.canvasContainer(in: context)
    #expect(container.expandedWidth == 300)
    #expect(container.expandedCenterY == 164)
    #expect(spec.canvasDisplaySide(in: container) == 92)
    #expect(spec.canvasBottomInset(in: container) == 16)
  }

  @Test func iPhoneCanvasesFitTheirWidthAndKeepTheStockSizeWhereItFits() {
    let se = LayoutPreset.iPhoneSE.context
    let seSpec = LayoutSpec.resolve(se)
    #expect(seSpec.canvasDisplaySide(in: seSpec.canvasContainer(in: se)) == 339)
    #expect(seSpec.onboardingCanvasSide(in: CGSize(width: 375, height: 647), horizontalPadding: 24) == 327)

    let phone = LayoutPreset.iPhone17.context
    let phoneSpec = LayoutSpec.resolve(phone)
    #expect(phoneSpec.canvasDisplaySide(in: phoneSpec.canvasContainer(in: phone)) == CANVAS_SIZE)
    #expect(phoneSpec.onboardingCanvasSide(in: CGSize(width: 402, height: 781), horizontalPadding: 24) == CANVAS_SIZE)
  }

  @Test func gridHelperHonorsTheColumnCount() {
    let position = CalendarGridHelper.gridPosition(forItemIndex: 30, viewMode: .year, columns: 24, year: 2026)
    #expect(position.row == 1)
    #expect(position.col == 6)
    #expect(CalendarGridHelper.totalRows(forItemCount: 365, viewMode: .year, columns: 24, year: 2026) == 16)
    #expect(CalendarGridHelper.itemIndex(forRow: 1, col: 6, viewMode: .year, columns: 24, year: 2026) == 30)
  }

  // MARK: - Motion

  @Test func everyClassSharesTheDefaultTransitionSpring() {
    for preset in LayoutPreset.all {
      let spec = LayoutSpec.resolve(preset.context)
      #expect(spec.transitionResponse == 0.36, "\(preset.name)")
      #expect(spec.transitionDampingFraction == 0.8, "\(preset.name)")
    }
  }

  // MARK: - Grid padding cap

  @Test func gridPaddingIsUncappedOnPhones() {
    let spec = LayoutSpec.resolve(LayoutPreset.iPhone17.context)
    #expect(spec.gridHorizontalPadding(forContainerWidth: 402) == 40)
    #expect(spec.gridHorizontalPadding(forContainerWidth: 951) == 40)
  }

  @Test func gridPaddingGrowsToHoldTheCap() {
    let spec = LayoutSpec.resolve(LayoutPreset.duoInnerPortrait.context)
    #expect(spec.gridHorizontalPadding(forContainerWidth: 669) == 74.5)  // (669 - 520) / 2
    // A narrow column keeps the plain padding rather than going below it.
    #expect(spec.gridHorizontalPadding(forContainerWidth: 475) == 40)
  }

  // MARK: - Floating canvas container

  @Test func islandDeviceContainerHugsTheCutout() {
    let context = LayoutPreset.iPhone17.context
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
    let context = LayoutPreset.iPhoneSE.context
    let metrics = LayoutSpec.resolve(context).canvasContainer(in: context)
    #expect(metrics.horizontalInset == 10)
    #expect(metrics.topOffset == 20)
    #expect(metrics.topContentInset == 0)
    #expect(metrics.collapsedSize == .zero)
    #expect(metrics.expandedWidth == 355)  // 375 - 2 × 10
    #expect(metrics.contentCornerRadius == 12)  // 30 - 10 - 8
  }

  @Test func duoCoverContainerHidesInTheCameraHoleAndExpandsInTheSafeRegion() {
    let context = LayoutPreset.duoCover.context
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
    let context = LayoutPreset.iPhone17.context
    let metrics = LayoutSpec.resolve(context).canvasContainer(in: context)
    #expect(metrics.collapsedFrame == context.cutout.dynamicIslandFrame)
    #expect(metrics.expandedCenterX == 201)
  }

  @Test func iPadOpensTheCanvasLargeOverTheMiddleInEitherClass() {
    #expect(LayoutSpec.resolve(LayoutPreset.iPadMini.context).canvasPlacement == .centered)
    let context = LayoutPreset.iPadPro11.context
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
    let context = LayoutPreset.duoInnerLandscape.context
    let spec = LayoutSpec.resolve(context)
    #expect(spec.canvasPlacement == .centered)
    let panel = CGRect(x: 479.5, y: 0, width: 387.5, height: 669)
    let metrics = spec.canvasContainer(in: context, dockedTo: panel)
    #expect(metrics.expandedWidth == 511)  // 669 - 34 bottom - 2 × 12 - 100 chrome: the height decides
    #expect(metrics.expandedCenterX == 475.5)  // on the fold
    #expect(metrics.topOffset == 12)  // 317.5 - (511 + 100) / 2
    #expect(metrics.collapsedFrame == CGRect(x: 475.5, y: 317.5, width: 0, height: 0))
  }

  @Test func bookFoldedDuoDocksInTheEntryPanelWithTighterPadding() {
    let context = LayoutPreset.duoBook.context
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
    let context = LayoutPreset.duoTabletop.context
    let spec = LayoutSpec.resolve(context)
    #expect(spec.canvasPlacement == .belowFold)
    let metrics = spec.canvasContainer(in: context)
    #expect(metrics.topOffset == 475.5 + 12)
    #expect(metrics.expandedWidth == 331.5)  // 475.5 - 20 bottom - 2 × 12 - 100 chrome
    #expect(metrics.expandedCenterX == 334.5)
    #expect(LayoutSpec.resolve(LayoutPreset.duoInnerPortrait.context).canvasPlacement == .top)
  }

  @Test func dockedContainerNeverOutgrowsItsColumnHeight() {
    let context = LayoutPreset.duoInnerLandscape.context
    let spec = LayoutSpec.resolve(context)
    // A wide column on a short display: the square canvas plus chrome must fit.
    let panel = CGRect(x: 300, y: 0, width: 651, height: 669)
    let metrics = spec.canvasContainer(in: context, dockedTo: panel)
    #expect(metrics.expandedWidth == 511)  // 669 - 34 - 24 - 100
  }

  @Test func stackedSplitIgnoresTheDockFrame() {
    let context = LayoutPreset.iPhone17.context
    let spec = LayoutSpec.resolve(context)
    let panel = CGRect(x: 0, y: 437, width: 402, height: 437)
    #expect(spec.canvasContainer(in: context, dockedTo: panel) == spec.canvasContainer(in: context))
  }

  @Test func capWiderThanTheSceneIsIgnored() {
    var spec = LayoutSpec.resolve(LayoutPreset.iPhone17.context)
    spec.canvasContainerMaxWidth = 900
    let metrics = spec.canvasContainer(in: LayoutPreset.iPhone17.context)
    #expect(metrics.expandedWidth == 374)
    #expect(metrics.horizontalInset == 14)
  }
}
