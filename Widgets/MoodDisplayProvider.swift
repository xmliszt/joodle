//
//  MoodDisplayProvider.swift
//  Widgets
//

import AppIntents
import WidgetKit

extension WidgetMoodDisplay: AppEnum {
  static let typeDisplayRepresentation: TypeDisplayRepresentation = "Show"
  static let caseDisplayRepresentations: [WidgetMoodDisplay: DisplayRepresentation] = [
    .doodles: "Doodles",
    .coloredDoodles: "Doodles colored by mood",
    .faces: "Mood faces",
  ]
}

protocol MoodDisplayConfiguration: WidgetConfigurationIntent {
  var display: WidgetMoodDisplay { get }
}

struct MoodDisplayIntent: MoodDisplayConfiguration {
  static let title: LocalizedStringResource = "Show"

  @Parameter(title: "Show", default: .doodles)
  var display: WidgetMoodDisplay
}

/// The same option as `MoodDisplayIntent`, starting on faces.
struct MoodFacesIntent: MoodDisplayConfiguration {
  static let title: LocalizedStringResource = "Show"

  @Parameter(title: "Show", default: .faces)
  var display: WidgetMoodDisplay
}

protocol MoodDisplayEntry: TimelineEntry {
  /// `nil` until `MoodDisplayProvider` sets it; the widget then shows plain doodles.
  var moods: WidgetMoods? { get set }
}

/// Adds the day moods and the chosen display to another provider's timeline.
struct MoodDisplayProvider<Base: TimelineProvider, Intent: MoodDisplayConfiguration>: AppIntentTimelineProvider
where Base.Entry: MoodDisplayEntry {
  let base: Base

  func placeholder(in context: Context) -> Base.Entry {
    base.placeholder(in: context)
  }

  func snapshot(for configuration: Intent, in context: Context) async -> Base.Entry {
    let entry = await withCheckedContinuation { continuation in
      base.getSnapshot(in: context) { continuation.resume(returning: $0) }
    }
    return withMoods([entry], display: configuration.display, isPreview: context.isPreview)[0]
  }

  func timeline(for configuration: Intent, in context: Context) async -> Timeline<Base.Entry> {
    let timeline = await withCheckedContinuation { continuation in
      base.getTimeline(in: context) { continuation.resume(returning: $0) }
    }
    return Timeline(entries: withMoods(timeline.entries, display: configuration.display), policy: timeline.policy)
  }

  private func withMoods(_ entries: [Base.Entry], display: WidgetMoodDisplay, isPreview: Bool = false) -> [Base.Entry] {
    var moodsByDate = WidgetDataManager.shared.loadMoods()
    // The widget gallery shows what the widget is for before the first mood.
    if isPreview && moodsByDate.isEmpty { moodsByDate = Self.sampleMoods(until: Date()) }
    return entries.map { entry in
      var entry = entry
      entry.moods = WidgetMoods(
        display: display, moodsByDate: moodsByDate, today: WidgetDataManager.dateString(from: entry.date))
      return entry
    }
  }

  /// Return made-up moods for the days of the year until this one, and at least the last 31 days.
  private static func sampleMoods(until date: Date) -> [String: Mood] {
    let calendar = Calendar.current
    let pattern: [Mood?] = [.good, .great, nil, .okay, .good, .low, .great, .okay, nil, .good, .awful]
    let days = max(31, calendar.ordinality(of: .day, in: .year, for: date) ?? 1)
    let moods = (0..<days).compactMap { daysAgo -> (String, Mood)? in
      guard let mood = pattern[daysAgo % pattern.count],
        let day = calendar.date(byAdding: .day, value: -daysAgo, to: date)
      else { return nil }
      return (WidgetDataManager.dateString(from: day), mood)
    }
    return Dictionary(uniqueKeysWithValues: moods)
  }
}
