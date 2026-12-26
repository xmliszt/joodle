//
//  MoodFace.swift
//  Joodle
//

import CoreGraphics
import Foundation

/// The hand-drawn face of each mood, in the stored doodle format.
enum MoodFace {
  /// The square of the drawing canvas every face is shown from. One crop for all
  /// five keeps their relative size and place.
  static let crop = CGRect(x: 52, y: 68, width: 228, height: 228)

  private static let strokes: [String: [DoodlePathData]] = {
    guard let url = Bundle.main.url(forResource: "mood-faces", withExtension: "json"),
          let data = try? Data(contentsOf: url),
          let faces = try? JSONDecoder().decode([String: [DoodlePathData]].self, from: data)
    else {
      assertionFailure("mood-faces.json is missing or unreadable")
      return [:]
    }
    return faces.mapValues { $0.map(enlarged) }
  }()

  private static let drawings = strokes.compactMapValues { try? JSONEncoder().encode($0) }

  /// Return the face's strokes, with the crop enlarged to the whole canvas.
  static func strokes(for mood: Mood) -> [DoodlePathData] { strokes[mood.rawValue] ?? [] }

  /// Return the same strokes as doodle drawing data.
  static func drawingData(for mood: Mood) -> Data? { drawings[mood.rawValue] }

  private static func enlarged(_ stroke: DoodlePathData) -> DoodlePathData {
    let scale = DOODLE_CANVAS_SIZE / crop.width
    return DoodlePathData(points: stroke.points.map {
      CGPoint(x: ($0.x - crop.minX) * scale, y: ($0.y - crop.minY) * scale)
    }, isDot: stroke.isDot)
  }

  /// Return the line width of a face `side` points wide: as drawn when large,
  /// thicker when small so the line does not disappear.
  static func lineWidth(side: CGFloat) -> CGFloat {
    max(DOODLE_LINE_WIDTH * side / crop.width, min(1.7, 1.35 + 0.025 * (side - 22)))
  }

  /// Return the `strokeMultiplier` that gives the doodle renderers this line width.
  static func strokeMultiplier(side: CGFloat) -> CGFloat {
    lineWidth(side: side) * DOODLE_CANVAS_SIZE / (DOODLE_LINE_WIDTH * side)
  }
}
