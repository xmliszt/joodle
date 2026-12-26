import Foundation

/// The drawn mood faces, in the app's stored stroke format.
enum FilmFace {
  /// The square of the drawing canvas that every face is shown from, so the five keep their relative size and place.
  private static let crop = CGRect(x: 52, y: 68, width: 228, height: 228)

  private static let faces: [String: [PathData]] = {
    guard let url = Bundle.main.url(forResource: "mood-faces", withExtension: "json"),
          let data = try? Data(contentsOf: url) else { return [:] }
    return (try? JSONDecoder().decode([String: [PathData]].self, from: data)) ?? [:]
  }()

  private static let doodles: [FilmMood: Doodle] = Dictionary(
    uniqueKeysWithValues: FilmMood.allCases.compactMap { mood in
      (try? JSONEncoder().encode(strokes(for: mood))).map { (mood, Doodle(drawingData: $0)) }
    })

  static func doodle(for mood: FilmMood) -> Doodle? { doodles[mood] }

  /// The face's strokes with the crop enlarged to the whole canvas.
  static func strokes(for mood: FilmMood) -> [PathData] {
    let scale = CANVAS_SIZE / crop.width
    return (faces[mood.rawValue] ?? []).map { stroke in
      PathData(points: stroke.points.map {
        CGPoint(x: ($0.x - crop.minX) * scale, y: ($0.y - crop.minY) * scale)
      }, isDot: stroke.isDot)
    }
  }

  /// Line width for a face `side` points wide: as drawn when large, thicker when small.
  static func lineWidth(side: CGFloat) -> CGFloat {
    max(DRAWING_LINE_WIDTH * side / crop.width, min(1.7, 1.35 + 0.025 * (side - 22)))
  }

  /// The `strokeMultiplier` that gives `DrawingDisplayView` this line width.
  static func strokeMultiplier(side: CGFloat) -> CGFloat {
    lineWidth(side: side) * CANVAS_SIZE / (DRAWING_LINE_WIDTH * side)
  }
}
