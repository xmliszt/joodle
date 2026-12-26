//
//  StrokePointsTests.swift
//  JoodleTests
//

import SwiftUI
import Testing

@testable import Joodle

struct StrokePointsTests {
  @Test func aStrokeSmallerThanTheLineWidthKeepsEveryPoint() {
    let tick = [CGPoint(x: 100, y: 100), CGPoint(x: 102, y: 101), CGPoint(x: 103, y: 103)]
    #expect(PathData(points: tick, isDot: false).makePath().strokePoints(isDot: false) == tick)
  }

  @Test func aDotWhoseEllipseRoundsWiderThanTheLineReturnsItsCenter() throws {
    let center = CGPoint(x: 380.0 / 3, y: 10)
    let points = PathData(points: [center], isDot: true).makePath().strokePoints(isDot: true)
    let point = try #require(points.first)
    #expect(points.count == 1)
    #expect(hypot(point.x - center.x, point.y - center.y) < 0.001)
  }

  @MainActor @Test func aStrokeSmallerThanTheLineWidthIsDrawnWhileItWiggles() throws {
    let tick = [CGPoint(x: 100, y: 100), CGPoint(x: 102, y: 101), CGPoint(x: 103, y: 103)]
    let drawing = try JSONEncoder().encode([PathData(points: tick, isDot: false)])
    let image = try #require(AnimatedDrawingRenderer().renderDrawingFrame(
      pathsWithMetadata: DrawingPathCache.shared.getPathsWithMetadata(for: drawing), progress: 1,
      size: CGSize(width: CANVAS_SIZE, height: CANVAS_SIZE), foregroundColor: .black, config: .default,
      wiggleFrame: 0))
    let pixels = try #require(image.cgImage?.dataProvider?.data as Data?)
    #expect(pixels.contains { $0 != 0 })
  }
}
