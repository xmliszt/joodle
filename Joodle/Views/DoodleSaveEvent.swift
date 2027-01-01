import Foundation

struct DoodleSaveEvent {
  private let isNew: Bool
  private let isToday: Bool
  private let drawing: Data

  struct Visit {
    private var counted = false

    mutating func record(
      _ saved: DayEntry.DrawingSlot?, replacing slot: DayEntry.DrawingSlot, tutorial: Bool
    ) -> DoodleSaveEvent? {
      guard !tutorial, !counted, let data = saved?.data, data != slot.data else { return nil }
      counted = true
      return DoodleSaveEvent(isNew: slot.data == nil, isToday: slot.date == .today(), drawing: data)
    }
  }

  var properties: [AnalyticsManager.PropertyKey: Bool] {
    [.isNew: isNew, .isToday: isToday, .hasPhoto: PhotoLink.read(drawing)?.role == .kept]
  }
}
