//
//  MoodColorTests.swift
//  JoodleTests
//

import SwiftUI
import Testing

@testable import Joodle

@MainActor
struct MoodColorTests {
  @Test(arguments: [
    (.awful, 0xB0123F, 0xF05E6F), (.low, 0x6236B0, 0x8770F9), (.okay, 0x2F86D6, 0x7DBDF7),
    (.good, 0x1E9A78, 0x61EBCA), (.great, 0xD07A00, 0xF7B03F), (nil, 0x84888F, 0xA3A8B0),
  ] as [(Mood?, Int, Int)])
  func eachMoodHasItsApprovedColorAndNoMoodIsGray(mood: Mood?, light: Int, dark: Int) {
    #expect(rgb(of: Mood.color(of: mood), in: .light) == light)
    #expect(rgb(of: Mood.color(of: mood), in: .dark) == dark)
  }

  @Test(arguments: [true, false])
  func aTintReplacesTheHighlightAndTheFutureFade(highlighted: Bool) throws {
    let stroke = PathData(points: [CGPoint(x: 20, y: 171), CGPoint(x: 322, y: 171)], isDot: false)
    let entry = DayEntry(body: "", createdAt: Date(), drawingData: try JSONEncoder().encode([stroke]))
    let view = DrawingDisplayView(
      entry: entry, displaySize: 342, dotStyle: .future, accent: false, highlighted: highlighted,
      immediateAppear: true, tint: Color(.sRGB, red: 0, green: 0, blue: 1))
    let image = try #require(ImageRenderer(content: view).cgImage)
    #expect(try image.pixel(atX: 171, y: 171) == [0, 0, 255, 255])
  }

  private func rgb(of color: Color, in style: UIUserInterfaceStyle) -> Int {
    let resolved = UIColor(color).resolvedColor(with: UITraitCollection(userInterfaceStyle: style))
    var (red, green, blue) = (CGFloat(0), CGFloat(0), CGFloat(0))
    resolved.getRed(&red, green: &green, blue: &blue, alpha: nil)
    return Int((red * 255).rounded()) << 16 | Int((green * 255).rounded()) << 8 | Int((blue * 255).rounded())
  }
}
