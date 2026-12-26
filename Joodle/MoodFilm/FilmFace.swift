import Foundation

/// Placeholder mood faces in the app's stored stroke format.
enum FilmFace {
  private static let doodles: [FilmMood: Doodle] = Dictionary(
    uniqueKeysWithValues: FilmMood.allCases.compactMap { mood in
      (try? JSONEncoder().encode(strokes(for: mood))).map { (mood, Doodle(drawingData: $0)) }
    })

  static func doodle(for mood: FilmMood) -> Doodle? { doodles[mood] }

  static func strokes(for mood: FilmMood) -> [PathData] {
    let head = arc(center: CGPoint(x: 171, y: 173), radius: CGSize(width: 122, height: 116),
                   from: -100, to: 268, wobble: 3)
    return [head] + features(of: mood)
  }

  private static func features(of mood: FilmMood) -> [PathData] {
    switch mood {
    case .awful:
      [line([(108, 126), (126, 142), (146, 154)]), line([(146, 126), (127, 141), (108, 156)]),
       line([(198, 126), (215, 142), (235, 154)]), line([(235, 125), (216, 141), (198, 156)]),
       line([(118, 232), (132, 214), (146, 230), (160, 211), (175, 229), (190, 211), (205, 230), (221, 213)])]
    case .low:
      [line([(106, 128), (124, 120), (143, 112)]), line([(199, 112), (218, 119), (236, 129)]),
       eye(at: 128), eye(at: 214),
       arc(center: CGPoint(x: 171, y: 246), radius: CGSize(width: 44, height: 30), from: 205, to: 335, wobble: 1)]
    case .okay:
      [eye(at: 128), eye(at: 214), line([(126, 217), (150, 220), (176, 217), (199, 219), (216, 216)])]
    case .good:
      [eye(at: 128), eye(at: 214),
       arc(center: CGPoint(x: 171, y: 192), radius: CGSize(width: 54, height: 42), from: 160, to: 20, wobble: 1)]
    case .great:
      [arc(center: CGPoint(x: 126, y: 153), radius: CGSize(width: 21, height: 21), from: 195, to: 345, wobble: 1),
       arc(center: CGPoint(x: 216, y: 153), radius: CGSize(width: 21, height: 21), from: 195, to: 345, wobble: 1),
       line([(108, 190), (140, 193), (172, 192), (205, 193), (235, 189)]),
       arc(center: CGPoint(x: 171, y: 190), radius: CGSize(width: 63, height: 60), from: 180, to: 0, wobble: 2)]
    }
  }

  private static func line(_ points: [(CGFloat, CGFloat)]) -> PathData {
    PathData(points: points.map { CGPoint(x: $0.0, y: $0.1) })
  }

  private static func eye(at x: CGFloat) -> PathData {
    arc(center: CGPoint(x: x, y: 149), radius: CGSize(width: 5, height: 9), from: 0, to: 370, wobble: 0)
  }

  private static func arc(center: CGPoint, radius: CGSize, from start: Double, to end: Double,
                          wobble: CGFloat) -> PathData {
    let steps = max(8, Int(abs(end - start) / 6))
    return PathData(points: (0...steps).map { step in
      let angle = (start + (end - start) * Double(step) / Double(steps)) * .pi / 180
      let drift = wobble * CGFloat(sin(Double(step) * 1.7) + 0.6 * sin(Double(step) * 0.61))
      return CGPoint(x: center.x + (radius.width + drift) * cos(angle),
                     y: center.y + (radius.height + drift) * sin(angle))
    })
  }
}
