import Foundation
import Testing
@testable import Joodle

struct FilmMoodTests {
  @Test func theStripStartsClearThenRunsFromAwfulToGreat() {
    #expect(FilmMood.frames.map { $0?.rawValue } == [nil, "awful", "low", "okay", "good", "great"])
    for (index, mood) in FilmMood.frames.enumerated() { #expect(FilmMood.frame(of: mood) == index) }
  }

  @Test(arguments: FilmMood.allCases)
  func facesDecodeAsStoredDoodlesInsideTheCanvas(mood: FilmMood) throws {
    let data = try #require(FilmFace.doodle(for: mood)).drawingData
    let strokes = try JSONDecoder().decode([PathData].self, from: data)
    #expect(strokes.count > 1)
    let canvas = CGRect(x: 0, y: 0, width: CANVAS_SIZE, height: CANVAS_SIZE).insetBy(dx: 8, dy: 8)
    #expect(strokes.allSatisfy { $0.points.allSatisfy(canvas.contains) })
  }

  @Test(arguments: [(11, 1.075), (22, 1.35), (36, 1.7), (60, 1.7), (114, 2.5)] as [(CGFloat, CGFloat)])
  func smallFacesKeepAReadableLine(side: CGFloat, width: CGFloat) {
    #expect(abs(FilmFace.lineWidth(side: side) - width) < 0.001)
  }
}
