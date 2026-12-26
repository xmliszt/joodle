//
//  WidgetMoodStore.swift
//  Joodle
//

import Foundation

/// The moods the app shares with its widgets. They have their own key because a
/// day can have a mood without a doodle or note, and so without a widget entry.
enum WidgetMoodStore {
  static let key = "widgetMoods"

  static func save(_ moodsByDate: [String: Mood], to defaults: UserDefaults) {
    defaults.set(moodsByDate.mapValues(\.rawValue), forKey: key)
  }

  /// Return each day's mood by its "yyyy-MM-dd" date.
  static func load(from defaults: UserDefaults) -> [String: Mood] {
    let rawValues = defaults.dictionary(forKey: key) as? [String: String] ?? [:]
    return rawValues.compactMapValues(Mood.init(rawValue:))
  }
}
