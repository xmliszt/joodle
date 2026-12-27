//
//  TodayMoodWidget.swift
//  Widgets
//

import SwiftUI
import WidgetKit

struct TodayMoodProvider: TimelineProvider {
  func placeholder(in context: Context) -> TodayMoodEntry {
    TodayMoodEntry(date: Date(), mood: .good, hasPremiumAccess: true)
  }

  func getSnapshot(in context: Context, completion: @escaping (TodayMoodEntry) -> Void) {
    let now = Date()
    completion(
      TodayMoodEntry(
        date: now,
        // The widget gallery shows a face when today has no mood.
        mood: mood(on: now) ?? (context.isPreview ? .good : nil),
        hasPremiumAccess: WidgetDataManager.shared.hasPremiumAccess()))
  }

  func getTimeline(in context: Context, completion: @escaping (Timeline<TodayMoodEntry>) -> Void) {
    let now = Date()
    let calendar = Calendar.current
    let midnight = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now))!
    let entries = TodayMoodEntry.timeline(
      mood: mood(on: now), now: now, midnight: midnight, status: WidgetDataManager.shared.subscriptionStatus)
    completion(Timeline(entries: entries, policy: .after(midnight)))
  }

  private func mood(on date: Date) -> Mood? {
    WidgetDataManager.shared.loadMoods()[WidgetDataManager.dateString(from: date)]
  }
}

struct TodayMoodWidgetView: View {
  let entry: TodayMoodEntry
  @Environment(\.widgetFamily) private var family
  @Environment(\.widgetRenderingMode) private var widgetRenderingMode

  private var isCircular: Bool { family == .accessoryCircular }

  var body: some View {
    Group {
      if !entry.hasPremiumAccess {
        TodayDoodleWidgetLockedView(family: family)
      } else if let mood = entry.mood {
        face(mood)
      } else {
        empty
      }
    }
    .frame(maxWidth: .infinity, maxHeight: .infinity)
    .widgetURL(URL(string: entry.hasPremiumAccess ? "joodle://today" : "joodle://paywall"))
    .containerBackground(for: .widget) {
      isCircular ? Color.clear : Color(UIColor.systemBackground)
    }
  }

  private func face(_ mood: Mood) -> some View {
    GeometryReader { geometry in
      let side = min(geometry.size.width, geometry.size.height)
      DoodleCanvasView(
        paths: MoodFace.strokes(for: mood), size: side,
        // Outside full color the system shows a mood color dimmer than `.primary`.
        strokeColor: widgetRenderingMode == .fullColor ? mood.color : .primary,
        strokeMultiplier: MoodFace.strokeMultiplier(side: side), renderScale: 1
      )
      .widgetAccentable()
      .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    .padding(isCircular ? 4 : 8)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text("Today's Mood"))
    .accessibilityValue(Text(mood.title))
  }

  private var empty: some View {
    VStack(spacing: 8) {
      Image(systemName: "face.dashed")
        .font(.appFont(size: isCircular ? 32 : 44))
        .foregroundStyle(.secondary)
      if !isCircular {
        Text("How’s today?")
          .font(.appFont(size: 13))
          .foregroundStyle(.secondary)
      }
    }
    .accessibilityElement(children: .ignore)
    .accessibilityLabel(Text("Today's Mood"))
    .accessibilityValue(Text("No mood"))
  }
}

struct TodayMoodWidget: Widget {
  let kind: String = "TodayMoodWidget"

  var body: some WidgetConfiguration {
    StaticConfiguration(kind: kind, provider: TodayMoodProvider()) { entry in
      TodayMoodWidgetView(entry: entry)
        .environment(\.locale, WidgetDataManager.shared.loadAppLocale() ?? .current)
    }
    .configurationDisplayName("Today's Mood")
    .description("Shows today's mood.")
    .supportedFamilies([.systemSmall, .accessoryCircular])
  }
}
