import SwiftUI
@testable import Joodle

struct LayoutFixture: Equatable {
  let name: String
  let size: CGSize
  var safeArea: EdgeInsets
  let modelName: String
  let idiom: UIUserInterfaceIdiom
  let reportedCornerRadius: CGFloat?
  var hingePosture: DisplayHinge.Posture = .flat
  /// Size of the whole screen, nil when the scene fills it.
  var screenSize: CGSize?
  var verticalBarEdge: HorizontalEdge?

  var hardware: ScreenHardware.Snapshot {
    ScreenHardware.Snapshot(
      modelName: modelName, idiom: idiom, reportedCornerRadius: reportedCornerRadius,
      dynamicIslandOverride: nil, screenSize: screenSize ?? size, verticalBarEdge: verticalBarEdge)
  }

  var context: LayoutContext {
    LayoutContext.resolve(
      probe: LayoutProbe(size: size, safeArea: safeArea),
      hardware: hardware,
      horizontalSizeClass: size.width >= 600 ? .regular : .compact,
      verticalSizeClass: size.height >= 600 ? .regular : .compact,
      hingePosture: hingePosture
    )
  }

  var landscape: LayoutFixture {
    LayoutFixture(
      name: name + " landscape", size: CGSize(width: size.height, height: size.width),
      safeArea: safeArea, modelName: modelName, idiom: idiom, reportedCornerRadius: reportedCornerRadius,
      hingePosture: hingePosture, screenSize: screenSize, verticalBarEdge: verticalBarEdge)
  }

  private static let sensorBarInsets = EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: ScreenHardware.Duo.sensorBarWidth)

  static let iPhoneSE = LayoutFixture(
    name: "iPhone SE (3rd gen)",
    size: CGSize(width: 375, height: 667),
    safeArea: EdgeInsets(top: 20, leading: 0, bottom: 0, trailing: 0),
    modelName: "iPhone SE (3rd generation)", idiom: .phone, reportedCornerRadius: nil)

  static let iPhone17 = LayoutFixture(
    name: "iPhone 17",
    size: CGSize(width: 402, height: 874),
    safeArea: EdgeInsets(top: 59, leading: 0, bottom: 34, trailing: 0),
    modelName: "iPhone 17", idiom: .phone, reportedCornerRadius: 62)

  static let iPhone17ProMax = LayoutFixture(
    name: "iPhone 17 Pro Max",
    size: CGSize(width: 440, height: 956),
    safeArea: EdgeInsets(top: 59, leading: 0, bottom: 34, trailing: 0),
    modelName: "iPhone 17 Pro Max", idiom: .phone, reportedCornerRadius: 62)

  static let duoCover = LayoutFixture(
    name: "iPhone Duo · cover",
    size: CGSize(width: 466, height: 678),
    safeArea: sensorBarInsets,
    modelName: ScreenHardware.Duo.modelName, idiom: .phone, reportedCornerRadius: 59, verticalBarEdge: .trailing)

  static let duoInnerLandscape = LayoutFixture(
    name: "iPhone Duo · inner, landscape",
    size: CGSize(width: 951, height: 669),
    safeArea: sensorBarInsets,
    modelName: ScreenHardware.Duo.modelName, idiom: .phone, reportedCornerRadius: 55, verticalBarEdge: .trailing)

  static let duoInnerPortrait = LayoutFixture(
    name: "iPhone Duo · inner, portrait",
    size: CGSize(width: 669, height: 951),
    safeArea: EdgeInsets(top: 82, leading: 0, bottom: 34, trailing: 0),
    modelName: "iPhone Duo", idiom: .phone, reportedCornerRadius: 55)

  static let duoBook = LayoutFixture(
    name: "iPhone Duo · inner, book",
    size: duoInnerLandscape.size, safeArea: duoInnerLandscape.safeArea,
    modelName: ScreenHardware.Duo.modelName, idiom: .phone, reportedCornerRadius: 55, hingePosture: .folded,
    verticalBarEdge: .trailing)

  static let duoTabletop = LayoutFixture(
    name: "iPhone Duo · inner, tabletop",
    size: duoInnerPortrait.size, safeArea: duoInnerPortrait.safeArea,
    modelName: ScreenHardware.Duo.modelName, idiom: .phone, reportedCornerRadius: 55, hingePosture: .folded)

  /// The left one of two apps in Split View: the window has no side inset.
  static let duoSplitViewLeft = LayoutFixture(
    name: "iPhone Duo · left in Split View",
    size: CGSize(width: 469, height: 669),
    safeArea: EdgeInsets(top: 0, leading: 0, bottom: 34, trailing: 0),
    modelName: ScreenHardware.Duo.modelName, idiom: .phone, reportedCornerRadius: 55,
    screenSize: duoInnerLandscape.size, verticalBarEdge: .leading)

  static let duoSplitViewRight = LayoutFixture(
    name: "iPhone Duo · right in Split View",
    size: duoSplitViewLeft.size,
    safeArea: sensorBarInsets,
    modelName: ScreenHardware.Duo.modelName, idiom: .phone, reportedCornerRadius: 55,
    screenSize: duoInnerLandscape.size, verticalBarEdge: .trailing)

  static let iPadMini = LayoutFixture(
    name: "iPad mini",
    size: CGSize(width: 744, height: 1133),
    safeArea: EdgeInsets(top: 32, leading: 0, bottom: 20, trailing: 0),
    modelName: "iPad mini (A17 Pro)", idiom: .pad, reportedCornerRadius: 18)

  static let iPadPro11 = LayoutFixture(
    name: "iPad Pro 11″",
    size: CGSize(width: 834, height: 1210),
    safeArea: EdgeInsets(top: 32, leading: 0, bottom: 20, trailing: 0),
    modelName: "iPad Pro (11-inch) (M5)", idiom: .pad, reportedCornerRadius: 18)

  static let iPadPro13 = LayoutFixture(
    name: "iPad Pro 13″",
    size: CGSize(width: 1032, height: 1376),
    safeArea: EdgeInsets(top: 24, leading: 0, bottom: 20, trailing: 0),
    modelName: "iPad Pro (13-inch) (M5)", idiom: .pad, reportedCornerRadius: 18)

  static let splitViewThird = LayoutFixture(
    name: "iPad Split View ⅓",
    size: CGSize(width: 320, height: 1133),
    safeArea: EdgeInsets(top: 24, leading: 0, bottom: 20, trailing: 0),
    modelName: "iPad mini (A17 Pro)", idiom: .pad, reportedCornerRadius: nil)

  static let all: [LayoutFixture] = [
    iPhoneSE, iPhone17, iPhone17ProMax,
    duoCover, duoInnerLandscape, duoBook, duoInnerPortrait, duoTabletop, duoSplitViewLeft, duoSplitViewRight,
    iPadMini, iPadMini.landscape,
    iPadPro11, iPadPro11.landscape,
    iPadPro13, iPadPro13.landscape,
    splitViewThird,
  ]
}
