//
//  MoodFaceTests.swift
//  JoodleTests
//

import CoreGraphics
import Foundation
import Testing

@testable import Joodle

struct MoodFaceTests {
  @Test(arguments: [
    (.awful, 3, 166), (.low, 4, 95), (.okay, 3, 84), (.good, 3, 120), (.great, 3, 421),
  ] as [(Mood, Int, Int)])
  func eachFaceKeepsItsDrawnStrokesInsideTheCanvas(mood: Mood, strokeCount: Int, pointCount: Int) throws {
    let strokes = try JSONDecoder().decode([PathData].self, from: #require(MoodFace.drawingData(for: mood)))
    #expect(strokes.count == strokeCount)
    let points = strokes.flatMap(\.points)
    #expect(points.count == pointCount)
    #expect(points.allSatisfy(CGRect(x: 0, y: 0, width: CANVAS_SIZE, height: CANVAS_SIZE).contains))
  }

  @Test func theSharedCropFillsTheCanvas() throws {
    let strokes = try JSONDecoder().decode([PathData].self, from: #require(MoodFace.drawingData(for: .awful)))
    let first = try #require(strokes.first?.points.first)
    // Drawn at (92.33, 106.67) on the canvas.
    #expect(abs(first.x - 60.5) < 0.01)
    #expect(abs(first.y - 58) < 0.01)
  }

  @Test(arguments: [(11, 1.075), (22, 1.35), (36, 1.7), (56, 1.7), (114, 2.5)] as [(CGFloat, CGFloat)])
  func aFaceKeepsAReadableLineAtEverySize(side: CGFloat, lineWidthPt: CGFloat) {
    #expect(abs(MoodFace.lineWidth(side: side) - lineWidthPt) < 0.001)
    let drawnLineWidthPt = DRAWING_LINE_WIDTH * MoodFace.strokeMultiplier(side: side) * side / CANVAS_SIZE
    #expect(abs(drawnLineWidthPt - lineWidthPt) < 0.001)
  }
}
