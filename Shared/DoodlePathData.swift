import Foundation

let DOODLE_CANVAS_SIZE: CGFloat = 342
let DOODLE_LINE_WIDTH: CGFloat = 5.0

struct DoodlePathData: Codable {
  let points: [CGPoint]
  let isDot: Bool

  init(points: [CGPoint], isDot: Bool = false) {
    self.points = points
    self.isDot = isDot
  }

  init(from decoder: Decoder) throws {
    let container = try decoder.container(keyedBy: CodingKeys.self)
    points = try container.decode([CGPoint].self, forKey: .points)
    isDot = try container.decodeIfPresent(Bool.self, forKey: .isDot) ?? false
  }

  private enum CodingKeys: String, CodingKey {
    case points
    case isDot
  }
}
