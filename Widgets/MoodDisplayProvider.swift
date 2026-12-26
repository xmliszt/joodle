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

struct MoodDisplayIntent: WidgetConfigurationIntent {
  static let title: LocalizedStringResource = "Show"

  @Parameter(title: "Show", default: .doodles)
  var display: WidgetMoodDisplay
}

protocol MoodDisplayEntry: TimelineEntry {
  /// `nil` until `MoodDisplayProvider` sets it; the widget then shows plain doodles.
  var moods: WidgetMoods? { get set }
}

/// Adds the day moods and the chosen display to another provider's timeline.
struct MoodDisplayProvider<Base: TimelineProvider>: AppIntentTimelineProvider where Base.Entry: MoodDisplayEntry {
  let base: Base

  func placeholder(in context: Context) -> Base.Entry {
    base.placeholder(in: context)
  }

  func snapshot(for configuration: MoodDisplayIntent, in context: Context) async -> Base.Entry {
    let entry = await withCheckedContinuation { continuation in
      base.getSnapshot(in: context) { continuation.resume(returning: $0) }
    }
    return withMoods([entry], display: configuration.display)[0]
  }

  func timeline(for configuration: MoodDisplayIntent, in context: Context) async -> Timeline<Base.Entry> {
    let timeline = await withCheckedContinuation { continuation in
      base.getTimeline(in: context) { continuation.resume(returning: $0) }
    }
    return Timeline(entries: withMoods(timeline.entries, display: configuration.display), policy: timeline.policy)
  }

  private func withMoods(_ entries: [Base.Entry], display: WidgetMoodDisplay) -> [Base.Entry] {
    let moodsByDate = WidgetDataManager.shared.loadMoods()
    return entries.map { entry in
      var entry = entry
      entry.moods = WidgetMoods(
        display: display, moodsByDate: moodsByDate, today: WidgetDataManager.dateString(from: entry.date))
      return entry
    }
  }
}
