import SwiftUI

final class ShareDoodleChoices {
  @Observable fileprivate final class Choice {
    var id: UUID?
  }

  var moving = Set<UUID>()
  private var days: [String: Choice] = [:]

  private func choice(for date: String) -> Choice {
    if let choice = days[date] { return choice }
    let choice = Choice()
    days[date] = choice
    return choice
  }

  func index(in entry: DayEntry) -> Int {
    guard let id = choice(for: entry.dateString).id else { return 0 }
    return entry.doodles.firstIndex { $0.id == id } ?? 0
  }

  func choose(_ index: Int, in entry: DayEntry) {
    let doodles = entry.doodles
    guard doodles.indices.contains(index) else { return }
    choice(for: entry.dateString).id = doodles[index].id
  }

  func entry(for day: DayEntry) -> DayEntry {
    let index = index(in: day)
    return index == 0 ? day : day.entryForSharingDoodle(at: index)
  }

  func entries(for style: ShareCardStyle, week: [DayEntry], month: [DayEntry], day: DayEntry? = nil) -> [DayEntry] {
    let entries = style.photoEntries(day: day, week: week, month: month)
    return style.hasDoodleChoices ? entries.map(entry(for:)) : entries
  }
}

extension EnvironmentValues {
  @Entry var shareDoodleChoices: ShareDoodleChoices?
  @Entry var preparedShareDrawings: Set<Data> = []
  @Entry var shareDoodleHint: String?
}

extension View {
  func shareDoodles(_ choices: ShareDoodleChoices, for style: ShareCardStyle, prepared: [Data]) -> some View {
    environment(\.shareDoodleChoices, style.hasDoodleChoices ? choices : nil)
      .environment(\.preparedShareDrawings, Set(prepared))
  }
}

struct ShareDoodleHint {
  static let limit = 3

  static func date(for style: ShareCardStyle, selected: ShareCardStyle, week: [DayEntry], month: [DayEntry]) -> String? {
    guard style == selected else { return nil }
    return style.photoEntries(day: nil, week: week, month: month)
      .filter { $0.doodleCount > 1 }.map(\.dateString).min()
  }

  static func begin(count: inout Int, reduced: Bool) -> Bool {
    guard count < limit, !reduced else { return false }
    count += 1
    return true
  }
}

extension ShareCardStyle {
  var hasDoodleChoices: Bool {
    switch self {
    case .weekGrid, .monthGrid, .weekMoodDoodles, .monthMoodDoodles: true
    default: false
    }
  }
}
