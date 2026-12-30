import SwiftData

extension DayEntry.DrawingSlot {
  func move(
    to destination: CalendarDate, in context: ModelContext,
    commit: (ModelContext) throws -> Void = { try $0.save() }
  ) throws {
    guard destination != date else { throw PhotoError.staleDrawing }
    if context.hasChanges { try context.save() }
    let writer = ModelContext(context.container)
    writer.autosaveEnabled = false
    guard let source = try moveSource(in: writer) else { throw PhotoError.staleDrawing }
    let drawing = source.doodles[index]
    let target: DayEntry
    if let existing = try DayEntry.records(on: destination, in: writer).min(by: DayEntry.prefers) {
      target = existing
    } else {
      target = DayEntry(body: "", calendarDate: destination)
      writer.insert(target)
    }
    guard target.appendDoodle(
      drawingData: drawing.drawingData, thumbnail20: drawing.thumbnail20, thumbnail200: drawing.thumbnail200
    ) else { throw PhotoError.staleDrawing }
    source.removeDoodle(at: index)
    if source.isEmpty { writer.delete(source) }
    try commit(writer)
  }
}
