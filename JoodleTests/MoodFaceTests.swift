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
      #expect(store.document.takes(for: .good).map(\.isChosen) == [false, true])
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
    document.appBuild = "older"
    document.appVersion = "older"
    document.setStrokes([outline, shortTick, dot], id: UUID(), mood: .low)
    let root = try #require(try JSONSerialization.jsonObject(with: document.encoded()) as? [String: Any])
    #expect(root["formatVersion"] as? Int == 1)
    #expect(root["appBuild"] as? String == AppEnvironment.buildNumber)
    #expect(root["appVersion"] as? String == AppEnvironment.appVersion)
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
      let reopened = MoodFaceStore(directory: directory)
      reopened.load()
      #expect(reopened.document.takes == store.document.takes)
    }
  }

  @Test func unreadableFileIsKeptWhenANewTakeIsSaved() throws {
    try withDirectory { directory in
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      let broken = Data("broken".utf8)
      try broken.write(to: directory.appending(path: "mood-faces.json"))
      let store = MoodFaceStore(directory: directory)
      store.load()
      store.update { $0.setStrokes([outline], id: UUID(), mood: .great) }
      #expect(store.unreadableFileMessage != nil)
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
    #expect(local.takes.map(\.isChosen) == [true, false])
    #expect(local.takes.first?.id == id)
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

  @Test func aBlankCanvasAddsNoTakeAndAnErasedTakeIsDroppedOnReopening() {
    withDirectory { directory in
      let store = MoodFaceStore(directory: directory)
      let (kept, erased) = (UUID(), UUID())
      store.update {
        $0.setStrokes([], id: UUID(), mood: .low)
        $0.setStrokes([outline], id: erased, mood: .low)
        $0.setStrokes([dot], id: kept, mood: .low)
        $0.setStrokes([], id: erased, mood: .low)
      }
      #expect(store.document.takes.map(\.id) == [erased, kept])
      let reopened = MoodFaceStore(directory: directory)
      reopened.load()
      #expect(reopened.document.takes.map(\.id) == [kept])
      #expect(reopened.document.chosenTake(for: .low)?.id == kept)
    }
  }

  @Test func importSkipsAnEmptyTakeAndChoosesATakeForAMoodWithoutAChoice() {
    var imported = MoodFaceDocument()
    imported.takes = [
      MoodFaceTake(mood: .low, strokes: []),
      MoodFaceTake(mood: .low, strokes: [outline]),
    ]
    var local = MoodFaceDocument()
    let counts = local.merge(imported)
    #expect(counts.added == 1)
    #expect(counts.identical == 0)
    #expect(local.takes.map(\.strokes) == [[outline]])
    #expect(local.chosenTake(for: .low) != nil)
  }

  @Test func editingACopyKeepsTheOriginalAndMovesTheChoice() {
    let (original, copy) = (UUID(), UUID())
    var document = MoodFaceDocument()
    document.setStrokes([outline], id: original, mood: .good)
    document.copyTake(id: original, as: copy)
    document.setStrokes([dot], id: copy, mood: .good)
    #expect(document.takes.map(\.strokes) == [[outline], [dot]])
    #expect(document.takes.map(\.isChosen) == [false, true])
  }

  @Test func removingACopyGivesTheChoiceBackToItsOriginal() {
    let (original, copy) = (UUID(), UUID())
    var document = MoodFaceDocument()
    document.setStrokes([outline], id: original, mood: .good)
    document.setStrokes([shortTick], id: UUID(), mood: .good)
    document.copyTake(id: original, as: copy)
    document.removeCopy(id: copy, of: original)
    #expect(document.takes.map(\.strokes) == [[outline], [shortTick]])
    #expect(document.chosenTake(for: .good)?.id == original)
  }

  @Test func removingACopyThatWasNotChosenLeavesTheChoiceAlone() {
    let (chosen, original, copy) = (UUID(), UUID(), UUID())
    var document = MoodFaceDocument()
    document.setStrokes([outline], id: chosen, mood: .good)
    document.setStrokes([shortTick], id: original, mood: .good)
    document.copyTake(id: original, as: copy)
    document.removeCopy(id: copy, of: original)
    #expect(document.chosenTake(for: .good)?.id == chosen)
  }

  @Test func loadingAgainKeepsTakesThatAreNotOnDisk() throws {
    try withDirectory { directory in
      let store = MoodFaceStore(directory: directory)
      store.update { _ in }
      store.load()
      let empty = try Data(contentsOf: directory.appending(path: "mood-faces.json"))
      store.update { $0.setStrokes([dot], id: UUID(), mood: .good) }
      try empty.write(to: directory.appending(path: "mood-faces.json"))
      store.load()
      #expect(store.document.takes.count == 1)
    }
  }

  @Test func aFailedSaveIsReportedUntilASaveSucceeds() throws {
    try withDirectory { directory in
      try Data().write(to: directory)
      let store = MoodFaceStore(directory: directory)
      store.update { $0.setStrokes([dot], id: UUID(), mood: .good) }
      #expect(store.errorMessage != nil)
      try FileManager.default.removeItem(at: directory)
      store.update { _ in }
      #expect(store.errorMessage == nil)
    }
  }

  @Test func rejectsAStrokeWithoutPoints() throws {
    var document = MoodFaceDocument()
    document.takes = [MoodFaceTake(mood: .low, strokes: [PathData(points: [], isDot: true)])]
    let data = try document.encoded()
    #expect(throws: MoodFaceError.self) { try MoodFaceDocument(data: data) }
  }

  @Test func strokePointsReturnTheCenterOfADotWhoseEllipseRoundsWider() throws {
    let center = CGPoint(x: 380.0 / 3, y: 10)
    let points = PathData(points: [center], isDot: true).makePath().strokePoints(isDot: true)
    #expect(points.count == 1)
    let point = try #require(points.first)
    #expect(hypot(point.x - center.x, point.y - center.y) < 0.001)
  }

  @Test func strokePointsKeepAStrokeSmallerThanTheLineWidth() {
    #expect(shortTick.makePath().strokePoints(isDot: false) == shortTick.points)
  }
}
