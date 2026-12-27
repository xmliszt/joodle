//
//  WidgetMoods.swift
//  Joodle
//

import Foundation

/// What a calendar widget or share card shows for each day.
enum WidgetMoodDisplay: String, CaseIterable {
  case doodles
  case coloredDoodles
  case faces
}

/// Decides how a calendar widget or share card draws a day's mood.
struct WidgetMoods {
  enum Mark: Equatable {
    /// The day's doodle in its mood's color, gray without a mood.
    case doodle(Mood?)
    case face(Mood)
    /// A dot in the mood's color, gray without a mood.
    case dot(Mood?)
    case futureDot

    var mood: Mood? {
      switch self {
      case .doodle(let mood), .dot(let mood): mood
      case .face(let mood): mood
      case .futureDot: nil
      }
    }

    /// If `true`, the day has neither a mood nor a doodle to show.
    var isEmptyDot: Bool { self == .dot(nil) || self == .futureDot }
  }

  let display: WidgetMoodDisplay
  let moodsByDate: [String: Mood]
  /// Today as "yyyy-MM-dd".
  let today: String

  /// Return the day's mood, or `nil` for a future day or a day without one.
  func mood(on dateString: String) -> Mood? {
    dateString > today ? nil : moodsByDate[dateString]
  }

  /// Return made-up moods for the widget gallery: the year of `date` and a week on
  /// each side, with a few empty days, as if all of them were over.
  static func sample(
    _ display: WidgetMoodDisplay, around date: Date, dateString: (Date) -> String
  ) -> WidgetMoods {
    let calendar = Calendar.current
    let year = calendar.dateInterval(of: .year, for: date) ?? DateInterval(start: date, duration: 0)
    let pattern: [Mood?] = [.good, .great, nil, .okay, .good, .low, .great, .okay, nil, .good, .awful]
    let days = calendar.dateComponents([.day], from: year.start, to: year.end).day ?? 0
    let dates = (-7..<days + 7).compactMap { calendar.date(byAdding: .day, value: $0, to: year.start) }.map(dateString)
    let moods = zip(dates, dates.indices).compactMap { day, index in
      pattern[index % pattern.count].map { (day, $0) }
    }
    return WidgetMoods(display: display, moodsByDate: Dictionary(uniqueKeysWithValues: moods), today: dates.last ?? "")
  }

  /// Return whether the widget gallery needs made-up days, because none of the
  /// days with a doodle would show it in its mood's color.
  func needsSampleDoodles(on doodleDays: [String]) -> Bool {
    display == .coloredDoodles && !doodleDays.contains { mood(on: $0) != nil }
  }

  /// Return how to draw a day, or `nil` for a plain doodle.
  /// - Parameter fullColor: `false` in the tinted and clear styles, which lose
  ///   the mood colors and so show faces instead. A doodle without a mood stays.
  func mark(on dateString: String, hasDrawing: Bool, fullColor: Bool) -> Mark? {
    let mood = mood(on: dateString)
    switch (display, fullColor) {
    case (.doodles, _):
      return nil
    case (.coloredDoodles, _) where hasDrawing && (fullColor || mood == nil):
      return .doodle(mood)
    case (.coloredDoodles, true):
      return dateString > today ? .futureDot : .dot(mood)
    case (.coloredDoodles, false), (.faces, _):
      if let mood { return .face(mood) }
      return dateString > today ? .futureDot : .dot(nil)
    }
  }
}
