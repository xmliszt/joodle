import SwiftData
import SwiftUI

enum PhotoRoll: Equatable {
  case week(year: Int, start: Date)
  case month(year: Int, month: Int)

  struct Frame: Equatable {
    let date: Date
    let drawing: Data
  }

  struct Picture {
    let date: Date
    let image: PhotoPicture?
  }

  var isWeek: Bool {
    if case .week = self { return true }
    return false
  }

  var year: Int {
    switch self {
    case .week(let year, _), .month(let year, _): year
    }
  }

  func title(locale: Locale) -> String {
    let formatter = DateFormatter()
    formatter.locale = locale
    switch self {
    case .week(_, let start):
      formatter.setLocalizedDateFormatFromTemplate("MMMd")
      let end = Calendar.current.date(byAdding: .day, value: 6, to: start) ?? start
      return "\(formatter.string(from: start)) - \(formatter.string(from: end))"
    case .month(_, let month):
      formatter.dateFormat = "MMMM"
      return formatter.string(from: CalendarDate(year: year, month: month, day: 1).displayDate)
    }
  }

  /// Find kept photos without loading the JPEGs or decoding their pixels.
  @concurrent func frames(in container: ModelContainer) async throws -> [Frame] {
    let context = ModelContext(container)
    let renderer = ShareCardRenderer.shared
    let entries = switch self {
    case .week(_, let start): renderer.loadEntriesForWeek(start, from: context)
    case .month(let year, let month): renderer.loadEntriesForMonth(year, month: month, from: context)
    }
    let candidates = entries.sorted { $0.dateString < $1.dateString }.flatMap { entry in
      entry.drawingBytes.compactMap { data in
        PhotoDrawing(data).map { (id: $0.photoID.uuidString, frame: Frame(date: entry.displayDate, drawing: data)) }
      }
    }
    let ids: [String?] = candidates.map { $0.id }
    let kept = PhotoLink.Role.kept.rawValue
    var photos = FetchDescriptor<DoodlePhoto>(predicate: #Predicate {
      ids.contains($0.photoID) && $0.role == kept && $0.imageData != nil
    })
    photos.propertiesToFetch = [\.photoID]
    let available = Set(try context.fetch(photos).compactMap(\.photoID))
    return candidates.filter { available.contains($0.id) }.map(\.frame)
  }

  func selection(_ candidates: [Frame], in context: ModelContext) throws -> [Frame] {
    guard candidates.count > 36 else { return candidates }
    let readable = try candidates.filter { frame in
      try Task.checkCancellation()
      return autoreleasepool {
        PhotoDrawing(frame.drawing)?.strokes != nil && (try? DoodlePhoto.resolve(frame.drawing, in: context)) != nil
      }
    }
    return Self.onFilm(readable)
  }

  static func onFilm(_ readable: [Frame]) -> [Frame] {
    guard readable.count > 36 else { return readable }
    return Dictionary(grouping: readable, by: \.date).values.compactMap(\.first).sorted { $0.date < $1.date }
  }

  @concurrent func pictures(_ candidates: [Frame], in container: ModelContainer) async throws -> [Picture] {
    let context = ModelContext(container)
    let frames = try selection(candidates, in: context)
    let side = Layout(count: frames.count, week: isWeek).side
    let width = PhotoDrawingStyle.lineWidth(side: side * 0.295)
    return try frames.compactMap { frame in
      try Task.checkCancellation()
      return autoreleasepool {
        guard let jpeg = try? DoodlePhoto.resolve(frame.drawing, in: context)?.imageData,
              let image = PhotoDrawing(frame.drawing)?.picture(
                jpeg: jpeg, pixels: Int(ceil(side * 1.5)), lineWidth: width) else { return nil }
        return Picture(date: frame.date, image: image)
      }
    }
  }

  struct Layout {
    let columns: Int
    let rows: Int
    let margin: CGFloat
    let centerY: CGFloat
    let scale: CGFloat
    let pitchScale: CGFloat
    var pitch: CGFloat { FilmGauge.framePitch * scale * pitchScale }
    var filmInset: CGFloat { (1080 - CGFloat(columns) * pitch) / 2 }
    var side: CGFloat { 143 * scale }
    var gap: CGFloat { 23 * scale }

    init(count: Int, week: Bool) {
      let capacity: Int
      switch (week, count) {
      case (true, _): capacity = max(8, (count + 1) / 2)
      case (false, ...6): capacity = 3
      case (false, ...8): capacity = 4
      case (false, ...15): capacity = 5
      case (false, ...18): capacity = 6
      case (false, ...21): capacity = 7
      default: capacity = 8
      }
      columns = max(1, min(count, capacity))
      rows = (count + columns - 1) / columns
      margin = week ? 80 : 60
      // A short strip can extend beside the watermark on the week card.
      let height: CGFloat
      switch (week, count) {
      case (false, _): (height, centerY) = (770, 558)
      case (true, 1): (height, centerY) = (332, 322)
      case (true, 9...13): (height, centerY) = (312, 307)
      default: (height, centerY) = (254, 282)
      }
      let widthScale = (1080 - margin * 2) / (CGFloat(columns) * FilmGauge.framePitch)
      scale = min(widthScale, height / (CGFloat(rows) * FilmGauge.height + CGFloat(rows - 1) * 23))
      // Shorter strips would leave more than a quarter of a frame of extra space per photo.
      pitchScale = scale >= 0.8 * widthScale ? widthScale / scale : 1
    }
  }
}
