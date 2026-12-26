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
