//
//  LayoutOrientationPolicyTests.swift
//  JoodleTests
//

import CoreGraphics
import Testing
import UIKit
@testable import Joodle

struct LayoutOrientationPolicyTests {

  @Test func phonesStayPortrait() {
    #expect(LayoutOrientationPolicy.supportedOrientations(screenSize: LayoutFixture.iPhone17.size) == .portrait)
    #expect(LayoutOrientationPolicy.supportedOrientations(screenSize: LayoutFixture.iPhoneSE.size) == .portrait)
    #expect(LayoutOrientationPolicy.supportedOrientations(screenSize: LayoutFixture.iPhone17ProMax.size) == .portrait)
  }

  @Test func duoCoverStaysPortraitAndInnerRotates() {
    #expect(LayoutOrientationPolicy.supportedOrientations(screenSize: LayoutFixture.duoCover.size) == .portrait)
    #expect(LayoutOrientationPolicy.supportedOrientations(screenSize: LayoutFixture.duoInnerLandscape.size) == .all)
    #expect(LayoutOrientationPolicy.supportedOrientations(screenSize: LayoutFixture.duoInnerPortrait.size) == .all)
  }

  @Test func iPadsRotate() {
    #expect(LayoutOrientationPolicy.supportedOrientations(screenSize: LayoutFixture.iPadMini.size) == .all)
    #expect(LayoutOrientationPolicy.supportedOrientations(screenSize: LayoutFixture.iPadPro13.size) == .all)
  }

  @Test func noWindowMeansPortrait() {
    #expect(LayoutOrientationPolicy.supportedOrientations(for: nil) == .portrait)
  }
}
