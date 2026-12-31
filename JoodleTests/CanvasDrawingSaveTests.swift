import SwiftData
import SwiftUI
import Testing

@testable import Joodle

extension DoodlePhotoTests {
  @Test func distinguishesInsufficientStorageFromOtherWriteFailures() {
    #expect(CanvasDrawingSave.Failure(CocoaError(.fileWriteOutOfSpace)) == .outOfSpace)
    #expect(CanvasDrawingSave.Failure(CocoaError(.fileWriteUnknown)) == .other)
    let unrelated = NSError(domain: NSURLErrorDomain, code: CocoaError.fileWriteOutOfSpace.rawValue)
    #expect(CanvasDrawingSave.Failure(unrelated) == .other)
  }

  @MainActor
  private func photoSave(_ slot: Slot) throws -> CanvasDrawingSave {
    let image = UIImage(cgImage: try square(8))
    let photo = CanvasPhoto(image: image, position: .init(zoom: 1, rotation: .zero, offset: .zero), role: .kept(.white))
    return CanvasDrawingSave(slot: slot, photo: photo, original: nil, encoded: nil)
  }

  @MainActor
  @Test func mentionsDayCapacityOnlyForAnAppendToAFullDay() throws {
    let store = try canvas()
    let context = store.container.mainContext
    let bytes = try JSONEncoder().encode([line])
    let row = DayEntry(body: "", calendarDate: day, drawingData: bytes)
    context.insert(row)
    try context.save()
    let adding = Slot(date: day, entry: row, index: 1)
    #expect(try CanvasDrawingSave.Failure(rejected: adding, in: context) == .other)
    for _ in 1..<DayEntry.maxDoodlesPerDay {
      #expect(row.appendDoodle(drawingData: bytes, thumbnail20: nil, thumbnail200: nil))
    }
    try context.save()
    let editing = Slot(date: day, entry: row, index: 0)
    #expect(try CanvasDrawingSave.Failure(rejected: adding, in: context) == .dayFull)
    #expect(try CanvasDrawingSave.Failure(rejected: editing, in: context) == .other)
  }

  @MainActor
  @Test func preservesFourPointLinesAndTheCentersOfDotsInPhotoDrawings() throws {
    let store = try canvas()
    let context = store.container.mainContext
    let save = try photoSave(Slot(date: day, entry: nil, index: 0))
    let line = Path { path in
      path.move(to: .zero)
      path.addLine(to: CGPoint(x: 4, y: 0))
    }
    let dot = Path(ellipseIn: CGRect(x: 0, y: 0, width: 5, height: 5))
    let paths = save.strokes([line, dot], metadata: [.init(isDot: false), .init(isDot: true)])
    let saved = try #require(try save.write(paths, via: store, in: context))
    let data = try #require(saved.data)
    let result = try JSONDecoder().decode([PathData].self, from: data)
    #expect(result.first?.points == [.zero, CGPoint(x: 4, y: 0)])
    #expect(result.last?.points == [CGPoint(x: 2.5, y: 2.5)])
    #expect(result.last?.isDot == true)
    #expect(saved.photo?.ink == .white)
  }

  @MainActor
  @Test func rejectsALateThirdSlotAndPreservesBothEditsToTheFirstDrawing() throws {
    let store = try canvas()
    let context = store.container.mainContext
    let bytes = try JSONEncoder().encode([line])
    let row = DayEntry(body: "", calendarDate: day, drawingData: bytes)
    row.appendDoodle(drawingData: bytes, thumbnail20: nil, thumbnail200: nil)
    context.insert(row)
    try context.save()
    let first = try photoSave(Slot(date: day, entry: row, index: 0))
    let third = try photoSave(Slot(date: day, entry: row, index: 2))
    let remote = try JSONEncoder().encode([line, line])
    row.drawingData = remote
    row.appendDoodle(drawingData: bytes, thumbnail20: nil, thumbnail200: nil)
    try context.save()
    #expect(try third.write([line], via: store, in: context) == nil)
    #expect(try photos(store.container).isEmpty)
    #expect(try context.fetchCount(FetchDescriptor<DayEntry>()) == 1)
    let saved = try #require(try first.write([line], via: store, in: context))
    #expect(saved.entryID != row.persistentModelID)
    #expect(saved.photo?.ink == .white)
    #expect(try photos(store.container).count == 1)
    #expect(try context.fetchCount(FetchDescriptor<DayEntry>()) == 2)
    #expect(row.drawingData == remote)
  }

  @MainActor
  @Test func anEmptySlotStillAcceptsAPhotoAfterASecondNoteArrives() throws {
    let store = try canvas()
    let context = store.container.mainContext
    let note = DayEntry(body: "note", calendarDate: day)
    context.insert(note)
    try context.save()
    let save = try photoSave(Slot(date: day, entry: note, index: 0))
    context.insert(DayEntry(body: "from the iPad", calendarDate: day))
    try context.save()
    let saved = try #require(try save.write([line], via: store, in: context))
    #expect(saved.entryID == note.persistentModelID)
    #expect(saved.photo?.role == .kept)
    #expect(try photos(store.container).count == 1)
    #expect(try context.fetchCount(FetchDescriptor<DayEntry>()) == 2)
  }

  @MainActor
  @Test func aConcurrentNoteAndTheFirstPhotoBothSurvive() throws {
    let store = try canvas()
    let context = store.container.mainContext
    let first = try photoSave(Slot(date: day, entry: nil, index: 0))
    let note = DayEntry(body: "memo", calendarDate: day)
    context.insert(note)
    try context.save()
    let saved = try #require(try first.write([line], via: store, in: context))
    #expect(saved.entryID != note.persistentModelID)
    #expect(saved.photo?.ink == .white)
    let rows = try DayEntry.records(on: day, in: ModelContext(store.container))
    #expect(rows.count == 2)
    #expect(rows.contains { $0.body == "memo" && $0.doodleCount == 0 })
  }

  @MainActor
  @Test(arguments: ["note", "sibling", "empty"])
  func drawingAgainAfterABackgroundClearUsesTheSurvivingDay(_ remainder: String) throws {
    let store = try canvas()
    let context = store.container.mainContext
    let slot = try first(store.container)
    let entry = try #require(try slot.moveSource(in: context))
    let sibling = try JSONEncoder().encode([line, line])
    if remainder == "note" { entry.body = "note" }
    if remainder == "sibling" {
      #expect(entry.appendDoodle(drawingData: sibling, thumbnail20: nil, thumbnail200: nil))
    }
    try context.save()
    let original = try #require(try store.load(slot, enabled: true))
    let clear = CanvasDrawingSave(slot: slot, photo: nil, original: original, encoded: nil)
    let cleared = try #require(try clear.write([], via: store, in: context))
    #expect(cleared.entryID == (remainder == "empty" ? nil : slot.entryID))
    let restored = try #require(try photoSave(cleared).write([line], via: store, in: context))
    let rows = try DayEntry.records(on: day, in: ModelContext(store.container))
    #expect(rows.count == 1)
    #expect(rows.first?.body == (remainder == "note" ? "note" : ""))
    #expect(restored.index == (remainder == "sibling" ? 1 : 0))
    if remainder == "sibling" { #expect(rows.first?.drawingData == sibling) }
    #expect(restored.photo?.ink == .white)
  }

  @MainActor
  @Test(arguments: ["changed", "removed", "moved up"], [true, false])
  func erasingADoodleIsDoneOnlyWhenItIsGoneFromTheDay(_ change: String, hasPhoto: Bool) throws {
    let store = try canvas()
    let context = store.container.mainContext
    let above = try JSONEncoder().encode([line, line, line])
    let row = DayEntry(body: "note", calendarDate: day, drawingData: above)
    context.insert(row)
    try context.save()
    let empty = Slot(date: day, entry: row, index: 1)
    let first = hasPhoto ? try photoSave(empty) : CanvasDrawingSave(slot: empty, photo: nil, original: nil, encoded: nil)
    let slot = try #require(try first.write([line], via: store, in: context))
    let original = try store.load(slot, enabled: true)
    let remote = try JSONEncoder().encode([line, line])
    switch change {
    case "changed": row.updateDoodle(at: 1, drawingData: remote, thumbnail20: nil, thumbnail200: nil)
    case "removed": row.removeDoodle(at: 1)
    default: row.removeDoodle(at: 0)
    }
    try context.save()
    let left = row.doodles.map(\.drawingData)

    let erase = CanvasDrawingSave(slot: slot, photo: nil, original: original, encoded: nil)
    let saved = try erase.write([], via: store, in: context)
    #expect((saved == nil) == (change == "moved up"))
    #expect(row.doodles.map(\.drawingData) == left)

    guard let saved else { return }
    let undone = CanvasDrawingSave(slot: saved, photo: nil, original: nil, encoded: nil)
    #expect(try undone.write([line], via: store, in: context) != nil)
    #expect(try DayEntry.records(on: day, in: context).map(\.doodleCount) == [left.count + 1])
  }

  @MainActor
  @Test func linesOnlyCanSaveAndClearWithNoPhotoOrTrial() throws {
    let store = try canvas()
    let context = store.container.mainContext
    let empty = Slot(date: day, entry: nil, index: 0)
    let save = CanvasDrawingSave(slot: empty, photo: nil, original: nil, encoded: nil)
    let saved = try #require(try save.write([line], via: store, in: context))
    #expect(saved.photo == nil)
    let edit = CanvasDrawingSave(slot: saved, photo: nil, original: nil, encoded: nil)
    #expect(try edit.write(nil, via: store, in: context) == nil)
    #expect(try saved.moveSource(in: context) != nil)
    let cleared = try #require(try edit.write([], via: store, in: context))
    #expect(cleared.data == nil)
    #expect(try DayEntry.records(on: day, in: context).isEmpty)
  }

  @MainActor
  @Test func lockingWhileDrawingSavesThePhotoAndLinesBeforeResetAndKeepsThemOnFailure() throws {
    let store = try canvas()
    let camera = CameraReferenceContext()
    let image = UIImage(cgImage: try square(8))
    camera.backdropImage = image
    camera.strip.install(stop: .tracing, layout: .init(), reduced: false, animated: false)
    camera.strip.drag(0)
    camera.strip.drag(80)
    camera.lockEditing { false }
    #expect(camera.backdropImage === image)
    #expect(camera.strip.settled == .kept && !camera.strip.held)
    let slot = Slot(date: day, entry: nil, index: 0)
    var saved: Slot?
    camera.lockEditing {
      let photo = CanvasPhoto.result(
        hasLines: true, image: camera.backdropImage, position: .init(zoom: 1, rotation: .zero, offset: .zero),
        stop: camera.strip.saveStop, ink: .white, enabled: true, existing: nil)
      let save = CanvasDrawingSave(slot: slot, photo: photo, original: nil, encoded: nil)
      saved = try? save.write([line], via: store, in: store.container.mainContext, premium: false)
      return saved != nil
    }
    #expect(camera.backdropImage == nil)
    let result = try #require(saved)
    #expect(try store.load(result, enabled: true)?.stop == .kept)
    let bytes = try #require(result.data)
    #expect(try JSONDecoder().decode([PathData].self, from: bytes).first?.points == line.points)
  }

  @MainActor
  @Test func linesOnlyTrialRejectsLostAccessOrAChangedTarget() throws {
    let store = try canvas()
    let context = store.container.mainContext
    let slot = Slot(date: day, entry: nil, index: 0)
    let save = CanvasDrawingSave(slot: slot, photo: nil, original: nil, encoded: nil)
    let target = try #require(TrialTraceTarget(scene: UUID(), date: day, year: day.year, entry: nil))
    #expect(try save.write([line], via: store, in: context, trial: target, current: target, premium: false) == nil)
    #expect(try save.write([line], via: store, in: context, trial: target, current: nil, premium: true) == nil)
    let saved = try save.write([line], via: store, in: context, trial: target, current: target, premium: true)
    #expect(saved?.data != nil)
  }

  @MainActor
  @Test func trialPhotoRequiresPremiumAndTheOriginalOpenSlotInTheCurrentScene() throws {
    let store = try canvas()
    let context = store.container.mainContext
    let slot = Slot(date: day, entry: nil, index: 0)
    let save = try photoSave(slot)
    let other = try photoSave(Slot(date: day, entry: nil, index: 1))
    let target = try #require(TrialTraceTarget(scene: UUID(), date: day, year: day.year, entry: nil))
    #expect(save.accepts(target, current: target, premium: true, in: context))
    #expect(!save.accepts(target, current: nil, premium: true, in: context))
    #expect(!other.accepts(target, current: target, premium: true, in: context))
    #expect(try save.write([line], via: store, in: context, trial: target, current: target, premium: false) == nil)
    let created = try save.write([line], via: store, in: context, trial: target, current: target, premium: true)
    #expect(created?.photo?.role == .kept)
    #expect(!save.accepts(target, current: target, premium: true, in: context))
  }
}
