import SwiftUI
import Testing
@testable import Joodle

@MainActor
struct MoodFaceTests {
  private let outline = PathData(points: [CGPoint(x: 0.1, y: 1.0 / 3), CGPoint(x: 341.99999999999994, y: 200)])
  private let shortTick = PathData(points: [CGPoint(x: 100, y: 100), CGPoint(x: 101.5, y: 102.25), CGPoint(x: 103, y: 104)])
  private let dot = PathData(points: [CGPoint(x: 217.33333333333334, y: 120)], isDot: true)

  private func withDirectory(_ test: (URL) throws -> Void) rethrows {
    let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    try test(directory)
  }

  @Test func exportThenImportKeepsEveryStrokeIdentical() throws {
    try withDirectory { directory in
      let store = MoodFaceStore(directory: directory.appending(path: "a"))
      let redraw = UUID()
      store.update {
        for mood in MoodFace.allCases {
          $0.setStrokes([outline, shortTick, dot], id: UUID(), mood: mood)
        }
        $0.setStrokes([dot], id: redraw, mood: .good)
      }
      store.update { document in
        document.choose(document.takes.first { $0.id == redraw }!)
      }
      let file = try store.exportFile()

      let other = MoodFaceStore(directory: directory.appending(path: "b"))
      let first = try other.importFile(at: file)
      #expect(first.added == 6)
      #expect(other.document.takes == store.document.takes)

      let second = try other.importFile(at: file)
      #expect(second.added == 0)
      #expect(second.identical == 6)
      #expect(other.document.takes == store.document.takes)
    }
  }

  @Test func exportedStrokesAreNativeDoodleData() throws {
    var document = MoodFaceDocument()
    document.setStrokes([outline, shortTick, dot], id: UUID(), mood: .low)
    let root = try #require(try JSONSerialization.jsonObject(with: document.encoded()) as? [String: Any])
    #expect(root["formatVersion"] as? Int == 1)
    #expect(root["appBuild"] as? String == AppEnvironment.buildNumber)
    #expect(root["canvasSize"] as? Double == 342)
    let take = try #require((root["takes"] as? [[String: Any]])?.first)
    #expect(take["mood"] as? String == "low")
    #expect(take["isChosen"] as? Bool == true)
    let drawingData = try JSONSerialization.data(withJSONObject: try #require(take["strokes"]))
    #expect(try JSONDecoder().decode([PathData].self, from: drawingData) == [outline, shortTick, dot])
    #expect(DrawingPathCache().getPaths(for: drawingData).count == 3)
  }

  @Test func takesSurviveReopeningTheStore() throws {
    withDirectory { directory in
      let store = MoodFaceStore(directory: directory)
      store.update { $0.setStrokes([outline], id: UUID(), mood: .great) }
      #expect(MoodFaceStore(directory: directory).document.takes == store.document.takes)
    }
  }

  @Test func unreadableFileIsKeptWhenANewTakeIsSaved() throws {
    try withDirectory { directory in
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      let broken = Data("broken".utf8)
      try broken.write(to: directory.appending(path: "mood-faces.json"))
      let store = MoodFaceStore(directory: directory)
      store.update { $0.setStrokes([outline], id: UUID(), mood: .great) }
      let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
      #expect(try files.contains { try Data(contentsOf: $0) == broken })
    }
  }

  @Test func importKeepsALocalTakeAndChoiceWhenTheIDClashes() throws {
    let id = UUID()
    var local = MoodFaceDocument()
    local.setStrokes([outline], id: id, mood: .okay)
    var imported = MoodFaceDocument()
    imported.setStrokes([dot], id: id, mood: .okay)
    #expect(local.merge(imported).added == 1)
    #expect(local.takes.map(\.strokes) == [[outline], [dot]])
    #expect(local.chosenTake(for: .okay)?.id == id)
    #expect(Set(local.takes.map(\.id)).count == 2)
  }

  @Test func deletingTheChosenTakeChoosesTheLatestLeft() {
    let chosen = UUID()
    var document = MoodFaceDocument()
    for id in [chosen, UUID(), UUID()] { document.setStrokes([dot], id: id, mood: .awful) }
    document.remove(id: chosen)
    #expect(document.chosenTake(for: .awful)?.id == document.takes.last?.id)
  }

  @Test(arguments: [("formatVersion", 2), ("canvasSize", 300)])
  func rejectsAFileWithAnUnsupported(field: String, value: Int) throws {
    var root = try #require(try JSONSerialization.jsonObject(with: MoodFaceDocument().encoded()) as? [String: Any])
    root[field] = value
    let data = try JSONSerialization.data(withJSONObject: root)
    #expect(throws: MoodFaceError.self) { try MoodFaceDocument(data: data) }
  }

  @Test func verticesKeepAStrokeSmallerThanTheLineWidth() {
    #expect(shortTick.makePath().vertices == shortTick.points)
  }
}
