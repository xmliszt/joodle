import SwiftUI
import Testing
@testable import Joodle

struct DoodlePhotoCompatibilityTests {
  private struct PathData215: Codable {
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

    private enum CodingKeys: String, CodingKey { case points, isDot }
  }

  private struct Doodle215: Codable {
    var id: UUID
    var drawingData: Data
    var thumbnail20: Data?
    var thumbnail200: Data?
  }

  @Test func editingInkIn215DropsOnlyTheEditedDoodlesPhotoLink() throws {
    var original = PathData(points: [CGPoint(x: 12, y: 14), CGPoint(x: 62, y: 72)])
    original.photo = PhotoLink(role: .kept, zoom: 2, radians: 0.4, dx: 7, dy: 2, ink: .white)
    let bytes = try JSONEncoder().encode([original])
    let extras = try JSONEncoder().encode([Doodle(drawingData: bytes), Doodle(drawingData: bytes)])
    var legacy = try JSONDecoder().decode([Doodle215].self, from: extras)
    let decoded = try JSONDecoder().decode([PathData215].self, from: legacy[0].drawingData)
    let line = try #require(decoded.first)
    #expect(line.points == [CGPoint(x: 12, y: 14), CGPoint(x: 62, y: 72)])
    #expect(!line.isDot)

    var path = Path()
    path.addLines(line.points)
    let dot = Path(ellipseIn: CGRect(x: 40, y: 40, width: 5, height: 5))
    let edited = [PathData215(points: path.extractPoints(), isDot: line.isDot),
                  PathData215(points: dot.extractPoints(), isDot: true)]
    legacy[0].drawingData = try JSONEncoder().encode(edited)

    let saved = try JSONDecoder().decode([Doodle].self, from: JSONEncoder().encode(legacy))
    let strokes = try JSONDecoder().decode([PathData].self, from: saved[0].drawingData)
    #expect(strokes.map(\.points) == [line.points, [CGPoint(x: 42.5, y: 42.5)]])
    #expect(strokes.map(\.isDot) == [false, true])
    #expect(strokes.allSatisfy { $0.photo == nil })
    #expect(PhotoLink.read(saved[1].drawingData) == original.photo)
    #expect(saved[1].drawingData == bytes)
  }
}
