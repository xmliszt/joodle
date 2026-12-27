//
//  MoodCalendarWidgets.swift
//  Widgets
//

import SwiftUI
import WidgetKit

/// The Week widget, starting on mood faces.
struct WeekMoodWidget: Widget {
  let kind: String = "WeekMoodWidget"

  var body: some WidgetConfiguration {
    AppIntentConfiguration(
      kind: kind, intent: MoodFacesIntent.self, provider: MoodDisplayProvider(base: WeekGridWidgetProvider())
    ) { entry in
      WeekGridWidgetView(entry: entry)
        .environment(\.locale, WidgetDataManager.shared.loadAppLocale() ?? .current)
    }
    .configurationDisplayName("This Week's Moods")
    .description("View this week's moods at a glance.")
    .supportedFamilies([.systemMedium])
  }
}

/// The Month widget, starting on mood faces.
struct MonthMoodWidget: Widget {
  let kind: String = "MonthMoodWidget"

  var body: some WidgetConfiguration {
    AppIntentConfiguration(
      kind: kind, intent: MoodFacesIntent.self, provider: MoodDisplayProvider(base: MonthGridWidgetProvider())
    ) { entry in
      MonthGridWidgetView(entry: entry)
        .environment(\.locale, WidgetDataManager.shared.loadAppLocale() ?? .current)
    }
    .configurationDisplayName("This Month's Moods")
    .description("View this month's moods at a glance.")
    .supportedFamilies([.systemLarge])
  }
}

/// The Year widget with doodles, starting on mood faces.
struct YearMoodWidget: Widget {
  let kind: String = "YearMoodWidget"

  var body: some WidgetConfiguration {
    AppIntentConfiguration(
      kind: kind, intent: MoodFacesIntent.self, provider: MoodDisplayProvider(base: YearGridProvider())
    ) { entry in
      YearGridWidgetView(entry: entry, showJoodles: true, showEmptyDots: false)
        .environment(\.locale, WidgetDataManager.shared.loadAppLocale() ?? .current)
        .containerBackground(for: .widget) {
          Color(UIColor.systemBackground)
        }
    }
    .configurationDisplayName("This Year's Moods")
    .description("View your year of moods at a glance.")
    .supportedFamilies([.systemMedium, .systemLarge])
  }
}

/// The Week widget, starting on doodles colored by mood.
struct WeekColoredDoodlesWidget: Widget {
  let kind: String = "WeekColoredDoodlesWidget"

  var body: some WidgetConfiguration {
    AppIntentConfiguration(
      kind: kind, intent: ColoredDoodlesIntent.self,
      provider: MoodDisplayProvider(base: WeekGridWidgetProvider())
    ) { entry in
      WeekGridWidgetView(entry: entry)
        .environment(\.locale, WidgetDataManager.shared.loadAppLocale() ?? .current)
    }
    .configurationDisplayName("This Week by Mood")
    .description("View this week's Joodles colored by mood.")
    .supportedFamilies([.systemMedium])
  }
}

/// The Month widget, starting on doodles colored by mood.
struct MonthColoredDoodlesWidget: Widget {
  let kind: String = "MonthColoredDoodlesWidget"

  var body: some WidgetConfiguration {
    AppIntentConfiguration(
      kind: kind, intent: ColoredDoodlesIntent.self,
      provider: MoodDisplayProvider(base: MonthGridWidgetProvider())
    ) { entry in
      MonthGridWidgetView(entry: entry)
        .environment(\.locale, WidgetDataManager.shared.loadAppLocale() ?? .current)
    }
    .configurationDisplayName("This Month by Mood")
    .description("View this month's Joodles colored by mood.")
    .supportedFamilies([.systemLarge])
  }
}

/// The Year widget with doodles, starting on doodles colored by mood.
struct YearColoredDoodlesWidget: Widget {
  let kind: String = "YearColoredDoodlesWidget"

  var body: some WidgetConfiguration {
    AppIntentConfiguration(
      kind: kind, intent: ColoredDoodlesIntent.self,
      provider: MoodDisplayProvider(base: YearGridProvider())
    ) { entry in
      YearGridWidgetView(entry: entry, showJoodles: true, showEmptyDots: false)
        .environment(\.locale, WidgetDataManager.shared.loadAppLocale() ?? .current)
        .containerBackground(for: .widget) {
          Color(UIColor.systemBackground)
        }
    }
    .configurationDisplayName("This Year by Mood")
    .description("View your year of Joodles colored by mood.")
    .supportedFamilies([.systemMedium, .systemLarge])
  }
}
