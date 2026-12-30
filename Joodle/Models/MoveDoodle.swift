import SwiftData

extension DayEntry.DrawingSlot {
  @MainActor
  func move(
    to destination: CalendarDate, in context: ModelContext,
    commit: (ModelContext) throws -> Void = { try $0.save() }
  ) throws {
    guard destination != date else { throw PhotoError.staleDrawing }
    if context.hasChanges { try context.save() }
    defer { if context.hasChanges { context.rollback() } }
    guard try moveSource(in: ModelContext(context.container)) != nil,
          let source = try moveSource(in: context) else { throw PhotoError.staleDrawing }
    let drawing = source.doodles[index]
    let records = try DayEntry.records(on: destination, in: context)
    guard DayEntry.canMerge(records, reserving: 1) else { throw PhotoError.staleDrawing }
    let target: DayEntry
    if records.isEmpty {
      target = DayEntry(body: "", calendarDate: destination)
      context.insert(target)
    } else {
      target = DayEntry.mergeAndCleanup(entries: records, in: context, save: false)
    }
    guard target.appendDoodle(
      drawingData: drawing.drawingData, thumbnail20: drawing.thumbnail20, thumbnail200: drawing.thumbnail200
    ) else { throw PhotoError.staleDrawing }
    source.removeDoodle(at: index)
    if source.isEmpty { context.delete(source) }
    try commit(context)
  }
}
