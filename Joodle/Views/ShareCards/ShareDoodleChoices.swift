import SwiftUI

@Observable
final class ShareDoodleChoices {
  private var selected: [String: UUID] = [:]

  func index(in entry: DayEntry) -> Int {
    guard let id = selected[entry.dateString] else { return 0 }
    return entry.doodles.firstIndex { $0.id == id } ?? 0
  }

  func choose(_ index: Int, in entry: DayEntry) {
    let doodles = entry.doodles
    guard doodles.indices.contains(index) else { return }
    selected[entry.dateString] = doodles[index].id
  }

  func entry(for day: DayEntry) -> DayEntry {
    let index = index(in: day)
    return index == 0 ? day : day.entryForSharingDoodle(at: index)
  }

  func entries(for style: ShareCardStyle, week: [DayEntry], month: [DayEntry]) -> [DayEntry] {
    style.photoEntries(day: nil, week: week, month: month).map(entry(for:))
  }
}

extension EnvironmentValues {
  @Entry var shareDoodleChoices: ShareDoodleChoices?
}
