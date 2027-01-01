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

/// The same option as `MoodDisplayIntent`, starting on doodles colored by mood.
struct ColoredDoodlesIntent: MoodDisplayConfiguration {
  static let title: LocalizedStringResource = "Show"

  @Parameter(title: "Show", default: .coloredDoodles)
  var display: WidgetMoodDisplay
}

protocol MoodDisplayEntry: TimelineEntry {
  var dayEntries: [WidgetDayEntry] { get set }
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
    let moodsByDate = WidgetDataManager.shared.loadMoods()
    return entries.map { entry in
      var entry = entry
      entry.moods = WidgetMoods(
        display: display, moodsByDate: moodsByDate, today: WidgetDataManager.dateString(from: entry.date))
      if isPreview { fillPreview(&entry, display: display) }
      return entry
    }
  }

  /// Add made-up days to a preview in the widget gallery, which shows what the
  /// widget is for before the first mood.
  private func fillPreview(_ entry: inout Base.Entry, display: WidgetMoodDisplay) {
    guard let moods = entry.moods else { return }
    let sample = WidgetMoods.sample(display, around: entry.date, dateString: WidgetDataManager.dateString)
    if moods.moodsByDate.isEmpty {
      entry.moods =
        display == .faces
        ? sample : WidgetMoods(display: display, moodsByDate: sample.moodsByDate, today: moods.today)
    }
    let doodleDays = entry.dayEntries.filter { $0.drawingData != nil || $0.thumbnail != nil }.map(\.dateString)
    guard entry.moods?.needsSampleDoodles(on: doodleDays) == true else { return }
    let doodles = WidgetDataManager.sampleDoodles()
    guard !doodles.isEmpty else { return }
    entry.moods = sample
    entry.dayEntries = sample.moodsByDate.keys.sorted().enumerated().map { index, day in
      WidgetDayEntry(
        dateString: day, hasText: false, hasDrawing: true, thumbnail: nil, drawingData: doodles[index % doodles.count])
    }
  }
}

extension WidgetDataManager {
  /// Return a few made-up doodles as drawing data.
  static func sampleDoodles() -> [Data] {
    guard let url = Bundle.main.url(forResource: "sample-doodles", withExtension: "json"),
          let data = try? Data(contentsOf: url),
          let doodles = try? JSONDecoder().decode([[DoodlePathData]].self, from: data)
    else {
      assertionFailure("sample-doodles.json is missing or unreadable")
      return []
    }
    return doodles.compactMap { try? JSONEncoder().encode($0) }
  }
}
