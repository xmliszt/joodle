import SwiftData
import SwiftUI
import Testing

@testable import Joodle

extension DoodlePhotoTests {
  @MainActor
  private func photoSave(_ slot: Slot) throws -> CanvasDrawingSave {
    let image = UIImage(cgImage: try square(8))
    let photo = CanvasPhoto(image: image, position: .init(zoom: 1, rotation: .zero, offset: .zero), role: .kept(.white))
    return CanvasDrawingSave(slot: slot, photo: photo, original: nil, encoded: nil)
  }

  @MainActor
  @Test func preservesFourPointLinesAndTheCentersOfDotsInPhotoDrawings() throws {
    let store = try canvas()
    let context = ModelContext(store.container)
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
  @Test func rejectsALateThirdSlotAndAStaleFirstPhotoWithoutCreatingAnotherDay() throws {
    let store = try canvas()
    let context = ModelContext(store.container)
    let bytes = try JSONEncoder().encode([line])
    let row = DayEntry(body: "", calendarDate: day, drawingData: bytes)
    row.appendDoodle(drawingData: bytes, thumbnail20: nil, thumbnail200: nil)
    context.insert(row)
    try context.save()
    let first = try photoSave(Slot(date: day, entry: row, index: 0))
    let third = try photoSave(Slot(date: day, entry: row, index: 2))
    row.drawingData = try JSONEncoder().encode([line, line])
    row.appendDoodle(drawingData: bytes, thumbnail20: nil, thumbnail200: nil)
    try context.save()
    #expect(try third.write([line], via: store, in: context) == nil)
    #expect(throws: Slot.PhotoError.staleDrawing) {
      try first.write([line], via: store, in: context)
    }
    #expect(try photos(store.container).isEmpty)
    #expect(try ModelContext(store.container).fetchCount(FetchDescriptor<DayEntry>()) == 1)
    let retry = try photoSave(Slot(date: day, entry: row, index: 0))
    let saved = try retry.write([line], via: store, in: context)
    #expect(saved?.photo?.ink == .white)
  }

  @MainActor
  @Test func trialPhotoRequiresPremiumAndTheOriginalOpenSlotInTheCurrentScene() throws {
    let store = try canvas()
    let context = ModelContext(store.container)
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
