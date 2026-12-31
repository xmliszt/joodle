//
//  YearGridWidget.swift
//  Widgets
//
//  Created by Widget Extension
//

import SwiftUI
import WidgetKit

struct YearGridProvider: TimelineProvider {
  func placeholder(in context: Context) -> YearGridEntry {
    YearGridEntry(
      date: Date(),
      year: Calendar.current.component(.year, from: Date()),
      percentage: 0.0,
      dayEntries: [],
      hasPremiumAccess: true
    )
  }

  func getSnapshot(in context: Context, completion: @escaping (YearGridEntry) -> Void) {
    let hasPremiumAccess = WidgetDataManager.shared.hasPremiumAccess()
    let entry = YearGridEntry(
      date: Date(),
      year: Calendar.current.component(.year, from: Date()),
      percentage: calculateYearProgress(),
      dayEntries: hasPremiumAccess ? loadEntries() : [],
      hasPremiumAccess: hasPremiumAccess
    )
    completion(entry)
  }

  func getTimeline(in context: Context, completion: @escaping (Timeline<YearGridEntry>) -> Void) {
    let currentDate = Date()
    let year = Calendar.current.component(.year, from: currentDate)
    let percentage = calculateYearProgress()
    let hasPremiumAccess = WidgetDataManager.shared.hasPremiumAccess()
    let entries = hasPremiumAccess ? loadEntries() : []

    let entry = YearGridEntry(
      date: currentDate,
      year: year,
      percentage: percentage,
      dayEntries: entries,
      hasPremiumAccess: hasPremiumAccess
    )

    // Refresh every 15 minutes so widgets stay reasonably current for all users,
    // or at midnight to flip to the new day — whichever comes first.
    let calendar = Calendar.current
    let nextMidnight = calendar.date(
      byAdding: .day,
      value: 1,
      to: calendar.startOfDay(for: currentDate)
    )!
    let fifteenMinutesLater = currentDate.addingTimeInterval(900)
    let nextUpdate = min(nextMidnight, fifteenMinutesLater)

    let timeline = Timeline(entries: WidgetDataManager.shared.subscriptionStatus.timeline(startingWith: entry), policy: .after(nextUpdate))
    completion(timeline)
  }

  private func calculateYearProgress() -> Double {
    let calendar = Calendar.current
    let now = Date()
    let year = calendar.component(.year, from: now)

    guard
      let startOfYear = calendar.date(from: DateComponents(year: year, month: 1, day: 1))
    else {
      return 0.0
    }

    // Get total days in the year
    let daysInYear = calendar.range(of: .day, in: .year, for: startOfYear)?.count ?? 365

    // Get current day of year (1-indexed, so Jan 1 = 1)
    let currentDayOfYear = calendar.ordinality(of: .day, in: .year, for: now) ?? 1

    // Calculate progress: on the last day (e.g., day 365 of 365), this gives 100%
    return (Double(currentDayOfYear) / Double(daysInYear)) * 100.0
  }

  private func loadEntries() -> [WidgetDayEntry] {
    let widgetEntries = WidgetDataManager.shared.loadEntries()

    // YearGrid only uses thumbnails.
    // Drawing data is NOT needed here — skip loading it to save memory.
    return widgetEntries.map { entry in
      WidgetDayEntry(
        dateString: entry.dateString,
        hasText: entry.hasText,
        hasDrawing: entry.hasDrawing,
        thumbnail: entry.thumbnail,
        drawingData: nil
      )
    }
  }
}

struct YearGridEntry: MoodDisplayEntry, PremiumWidgetEntry {
  var date: Date
  let year: Int
  let percentage: Double
  var dayEntries: [WidgetDayEntry]
  var hasPremiumAccess: Bool
  var moods: WidgetMoods?
}

struct WidgetDayEntry {
  /// The timezone-agnostic date string in "yyyy-MM-dd" format
  let dateString: String
  let hasText: Bool
  let hasDrawing: Bool
  let thumbnail: Data?
  let drawingData: Data?

  /// Computed display date from dateString (for UI components that need Date)
  var date: Date {
    let components = dateString.split(separator: "-")
    if components.count == 3,
       let year = Int(components[0]),
       let month = Int(components[1]),
       let day = Int(components[2]) {
      var dateComponents = DateComponents()
      dateComponents.year = year
      dateComponents.month = month
      dateComponents.day = day
      return Calendar.current.date(from: dateComponents) ?? Date()
    }
    return Date()
  }

  var hasEntry: Bool {
    return hasText || hasDrawing
  }
}

struct YearGridWidgetView: View {
  var entry: YearGridProvider.Entry
  var showJoodles: Bool
  var showEmptyDots: Bool

  @Environment(\.widgetFamily) var widgetFamily
  @Environment(\.widgetRenderingMode) var widgetRenderingMode
  @Environment(\.displayScale) private var displayScale

  private var dotSize: CGFloat {
    widgetFamily == .systemMedium ? 4.5 : 6.5
  }

  private var horizontalPadding: CGFloat {
    widgetFamily == .systemMedium ? 12.0 : 18.0
  }

  // Check if widget should show locked view
  private var shouldShowLockedView: Bool {
    !entry.hasPremiumAccess
  }

  private func calculateDotsPerRow(availableWidth: CGFloat) -> Int {
    // Calculate how many dots can fit in the available width
    // Formula: (availableWidth + spacing) / (dotSize + spacing)
    let minSpacing: CGFloat = widgetFamily == .systemMedium ? 4.0 : 7.0
    let dotsPerRow = Int((availableWidth + minSpacing) / (dotSize + minSpacing))
    return max(1, dotsPerRow)
  }

  private func calculateSpacing(availableWidth: CGFloat, dotsCount: Int) -> CGFloat {
    // Calculate spacing to distribute dots evenly across the width
    guard dotsCount > 1 else { return 0 }
    let totalDotWidth = CGFloat(dotsCount) * dotSize
    let totalSpacing = availableWidth - totalDotWidth
    return totalSpacing / CGFloat(dotsCount - 1)
  }

  private var dateItems: [WidgetDateItem] {
    let calendar = Calendar.current
    guard let startOfYear = calendar.date(from: DateComponents(year: entry.year, month: 1, day: 1))
    else {
      return []
    }

    let daysInYear = calendar.range(of: .day, in: .year, for: startOfYear)?.count ?? 365

    return (0..<daysInYear).map { dayOffset in
      let date = calendar.date(byAdding: .day, value: dayOffset, to: startOfYear)!
      return WidgetDateItem(
        id: "\(dayOffset)",
        date: date
      )
    }
  }

  private var todayStart: Date {
    Calendar.current.startOfDay(for: Date())
  }

  /// Theme color loaded from shared preferences
  private var themeColor: Color {
    WidgetDataManager.shared.loadThemeColor()
  }

  private var entriesByDateKey: [String: WidgetDayEntry] {
    var lookup: [String: WidgetDayEntry] = [:]
    lookup.reserveCapacity(entry.dayEntries.count)

    // Use dateString directly as the key (timezone-agnostic)
    for dayEntry in entry.dayEntries {
      lookup[dayEntry.dateString] = dayEntry
    }
    return lookup
  }

  private func numberOfRows(dotsPerRow: Int) -> Int {
    dateItems.count / dotsPerRow + (dateItems.count.isMultiple(of: dotsPerRow) ? 0 : 1)
  }

  var body: some View {
    if shouldShowLockedView {
      YearGridWidgetLockedView(widgetFamily: widgetFamily)
        .widgetURL(URL(string: "joodle://paywall"))
        .containerBackground(for: .widget) {
          Color(UIColor.systemBackground)
        }
    } else {
      GeometryReader { geometry in
        VStack(alignment: .leading, spacing: widgetFamily == .systemMedium ? 10 : 14) {
          // Header
          HStack {
            Text(String(entry.year))
              .font(.appFont(size: 14))
              .foregroundColor(.primary)

            Spacer()

            Text(String(format: "%.1f%%", entry.percentage))
              .font(.appFont(size: 14))
              .foregroundColor(.primary)
          }
          .padding(.horizontal, horizontalPadding)

          // Grid
          let availableWidth = geometry.size.width - (horizontalPadding * 2)
          let dotsPerRow = calculateDotsPerRow(availableWidth: availableWidth)
          let spacing = calculateSpacing(availableWidth: availableWidth, dotsCount: dotsPerRow)
          let lookup = entriesByDateKey

          Group {
            if let moods = entry.moods, moods.display != .doodles {
              moodGrid(moods, dotsPerRow: dotsPerRow, spacing: spacing, lookup: lookup)
            } else {
              doodleGrid(dotsPerRow: dotsPerRow, spacing: spacing, lookup: lookup)
            }
          }
          .padding(.horizontal, horizontalPadding)
        }
        .padding(.top, widgetFamily == .systemMedium ? 4 : 16)
        .padding(.bottom, widgetFamily == .systemMedium ? 4 : 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
      }
      .containerBackground(for: .widget) {
        Color(UIColor.systemBackground)
      }
    }
  }

  /// The size of the grid and the frames of its doodles, which are twice as wide as their days.
  private func layout(dotsPerRow: Int, spacing: CGFloat) -> (size: CGSize, frames: [CGRect]) {
    let step = dotSize + spacing
    return (
      CGSize(
        width: CGFloat(dotsPerRow) * step - spacing + dotSize,
        height: CGFloat(numberOfRows(dotsPerRow: dotsPerRow)) * step - spacing + dotSize),
      dateItems.indices.map {
        CGRect(
          x: CGFloat($0 % dotsPerRow) * step, y: CGFloat($0 / dotsPerRow) * step,
          width: dotSize * 2, height: dotSize * 2)
      }
    )
  }

  /// Move the edges of `frame` to whole pixels of the screen, as the system does with a view.
  /// - Parameter origin: Where the canvas of `frame` is on the screen.
  private func aligned(_ frame: CGRect, in origin: CGPoint) -> CGRect {
    func edge(_ value: CGFloat, _ origin: CGFloat) -> CGFloat {
      (((origin + value) * displayScale).rounded() - (origin * displayScale).rounded()) / displayScale
    }
    let x = edge(frame.minX, origin.x)
    let y = edge(frame.minY, origin.y)
    return CGRect(
      x: x, y: y, width: edge(frame.maxX, origin.x) - x, height: edge(frame.maxY, origin.y) - y)
  }

  /// The days of a year without moods. One canvas holds all days, because a view
  /// for each day takes the widget over its memory limit.
  private func doodleGrid(dotsPerRow: Int, spacing: CGFloat, lookup: [String: WidgetDayEntry]) -> some View {
    let (size, frames) = layout(dotsPerRow: dotsPerRow, spacing: spacing)
    return GeometryReader { geometry in
      let origin = geometry.frame(in: .global).origin
      Canvas { context, _ in
        for (item, frame) in zip(dateItems, frames) {
          let day = getEntryForDate(item.date, using: lookup)
          let month = Calendar.current.component(.month, from: item.date)
          let opacity = getDotStyle(for: item.date).opacity
          let color = WidgetDataManager.shared.doodleStrokeColor(forMonth: month).opacity(opacity)
          if showJoodles, let thumbnail = day?.thumbnail, let image = UIImage(data: thumbnail)?.cgImage {
            draw(image, in: aligned(frame, in: origin), color: color, context: context)
          } else if showEmptyDots {
            // Rainbow tints empty days by month too.
            let empty = (WidgetDataManager.shared.emptyDotColor(forMonth: month) ?? .primary).opacity(opacity)
            let inset = dotSize * (showJoodles ? 0.75 : 0.625)
            context.fill(
              Circle().path(in: aligned(frame.insetBy(dx: inset, dy: inset), in: origin)),
              with: .color(day?.hasEntry == true ? color : empty))
          }
        }
      }
    }
    .frame(width: size.width, height: size.height)
    .padding(-dotSize / 2)
  }

  /// The days of a year with moods. One canvas holds all days, because a view
  /// for each day takes the widget over its memory limit. Faces have their own,
  /// because the tinted style gives them its accent color.
  private func moodGrid(
    _ moods: WidgetMoods, dotsPerRow: Int, spacing: CGFloat, lookup: [String: WidgetDayEntry]
  ) -> some View {
    let (size, frames) = layout(dotsPerRow: dotsPerRow, spacing: spacing)
    let days = zip(dateItems, frames).compactMap { item, frame -> MoodDay? in
      let entry = getEntryForDate(item.date, using: lookup)
      guard let mark = moods.mark(
        on: WidgetDataManager.dateString(from: item.date),
        hasDrawing: entry?.thumbnail != nil || entry?.drawingData != nil,
        fullColor: widgetRenderingMode.keepsMoodColors
      ), !mark.isEmptyDot || showEmptyDots else { return nil }
      return MoodDay(
        mark: mark, entry: entry, isFuture: item.date > todayStart,
        frame: aligned(frame, in: CGPoint(x: -dotSize / 2, y: -dotSize / 2)))
    }

    return ZStack {
      if moods.display == .coloredDoodles {
        FullColorLayer(size: size) {
          Canvas { context, _ in
            days.forEach { drawDoodle(of: $0, in: context) }
            days.forEach { drawDot(of: $0, in: context) }
          }
        }
      } else {
        Canvas { context, _ in days.forEach { drawDot(of: $0, in: context) } }
      }
      Canvas { context, _ in drawFaces(of: days, in: context) }
        .widgetAccentable()
    }
    .frame(width: size.width, height: size.height)
    .padding(-dotSize / 2)
  }

  private struct MoodDay {
    let mark: WidgetMoods.Mark
    let entry: WidgetDayEntry?
    let isFuture: Bool
    let frame: CGRect
  }

  private func drawDoodle(of day: MoodDay, in context: GraphicsContext) {
    guard case .doodle(let mood) = day.mark else { return }
    let color = Mood.color(of: mood).opacity(mood == nil && day.isFuture ? DoodleDotStyle.future.opacity : 1)
    if let data = day.entry?.drawingData, let paths = try? JSONDecoder().decode([DoodlePathData].self, from: data) {
      context.stroke(outline(of: paths, in: day.frame), with: .color(color), style: strokeStyle())
    } else if let image = day.entry?.thumbnail.flatMap(UIImage.init(data:))?.cgImage {
      draw(image, in: day.frame, color: color, context: context)
    }
  }

  private func draw(_ image: CGImage, in frame: CGRect, color: Color, context: GraphicsContext) {
    var doodle = context.resolve(Image(decorative: image, scale: 1).renderingMode(.template))
    doodle.shading = .color(color)
    context.draw(doodle, in: frame)
  }

  /// Draw all faces of a mood as one path, which takes less memory than a path
  /// for each stroke.
  private func drawFaces(of days: [MoodDay], in context: GraphicsContext) {
    let style = strokeStyle(multiplier: MoodFace.strokeMultiplier(side: dotSize * 2))
    for mood in Mood.allCases {
      var faces = Path()
      for day in days where day.mark == .face(mood) {
        faces.addPath(outline(of: MoodFace.strokes(for: mood), in: day.frame))
      }
      context.stroke(faces, with: .color(mood.color), style: style)
    }
  }

  private func drawDot(of day: MoodDay, in context: GraphicsContext) {
    let color: Color
    switch day.mark {
    case .dot(let mood): color = Mood.color(of: mood)
    case .futureDot: color = .primary.opacity(DoodleDotStyle.future.opacity)
    case .doodle, .face: return
    }
    context.fill(Path(ellipseIn: day.frame.insetBy(dx: dotSize * 0.75, dy: dotSize * 0.75)), with: .color(color))
  }

  private func strokeStyle(multiplier: CGFloat = 1) -> StrokeStyle {
    let width = DOODLE_LINE_WIDTH * dotSize * 2 / DOODLE_CANVAS_SIZE * multiplier
    return StrokeStyle(lineWidth: max(width, 1), lineCap: .round, lineJoin: .round)
  }

  private func outline(of paths: [DoodlePathData], in frame: CGRect) -> Path {
    let scale = frame.width / DOODLE_CANVAS_SIZE
    return Path { outline in
      for path in paths {
        outline.addLines(path.points.map { CGPoint(x: frame.minX + $0.x * scale, y: frame.minY + $0.y * scale) })
      }
    }
  }

  private func getDotStyle(for date: Date) -> DoodleDotStyle {
    if date < todayStart {
      return .past
    } else if Calendar.current.isDate(date, inSameDayAs: todayStart) {
      return .present
    }
    return .future
  }

  private func getEntryForDate(_ date: Date, using lookup: [String: WidgetDayEntry]) -> WidgetDayEntry? {
    lookup[WidgetDataManager.dateString(from: date)]
  }
}

struct WidgetDateItem: Identifiable {
  var id: String
  var date: Date
}

// MARK: - Widget definitions
// MARK: - Year Grid Widget Locked View (Premium Required)

struct YearGridWidgetLockedView: View {
  let widgetFamily: WidgetFamily

  private var themeColor: Color {
    WidgetDataManager.shared.loadThemeColor()
  }

  var body: some View {
    VStack(spacing: widgetFamily == .systemLarge ? 16 : 8) {
      Image(systemName: "crown.fill")
        .font(.appFont(size: widgetFamily == .systemLarge ? 40 : (widgetFamily == .systemMedium ? 28 : 24)))
        .foregroundStyle(
          LinearGradient(
            colors: [themeColor.opacity(0.5), themeColor],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
          )
        )

      VStack(spacing: 4) {
        Text("Joodle Pro")
          .font(widgetFamily == .systemLarge ? .appHeadline() : .appCaption(weight: .bold))
          .foregroundColor(.primary)

        Text("Upgrade to unlock widgets")
          .font(widgetFamily == .systemLarge ? .appSubheadline() : .appCaption2())
          .foregroundColor(.secondary)
          .multilineTextAlignment(.center)
          .lineSpacing(4)
      }
    }
    .padding()
  }
}

struct YearGridWidget: Widget {
  let kind: String = "YearGridWidget"

  var body: some WidgetConfiguration {
    StaticConfiguration(kind: kind, provider: YearGridProvider()) { entry in
      YearGridWidgetView(entry: entry, showJoodles: false, showEmptyDots: true)
        .environment(\.locale, WidgetDataManager.shared.loadAppLocale() ?? .current)
        .containerBackground(for: .widget) {
          Color(UIColor.systemBackground)
        }
    }
    .configurationDisplayName("Year Progress")
    .description("View your year progress at a glance.")
    .supportedFamilies([.systemMedium, .systemLarge])
  }
}

struct YearGridJoodleWidget: Widget {
  let kind: String = "YearGridJoodleWidget"

  var body: some WidgetConfiguration {
    AppIntentConfiguration(
      kind: kind, intent: MoodDisplayIntent.self, provider: MoodDisplayProvider(base: YearGridProvider())
    ) { entry in
      YearGridWidgetView(entry: entry, showJoodles: true, showEmptyDots: true)
        .environment(\.locale, WidgetDataManager.shared.loadAppLocale() ?? .current)
        .containerBackground(for: .widget) {
          Color(UIColor.systemBackground)
        }
    }
    .configurationDisplayName("Year Progress (Joodles)")
    .description("View your year progress with Joodles.")
    .supportedFamilies([.systemMedium, .systemLarge])
  }
}

struct YearGridJoodleNoEmptyDotsWidget: Widget {
  let kind: String = "YearGridJoodleNoEmptyDotsWidget"

  var body: some WidgetConfiguration {
    AppIntentConfiguration(
      kind: kind, intent: MoodDisplayIntent.self, provider: MoodDisplayProvider(base: YearGridProvider())
    ) { entry in
      YearGridWidgetView(entry: entry, showJoodles: true, showEmptyDots: false)
        .environment(\.locale, WidgetDataManager.shared.loadAppLocale() ?? .current)
        .containerBackground(for: .widget) {
          Color(UIColor.systemBackground)
        }
    }
    .configurationDisplayName("Year Progress (Joodles Only)")
    .description("View your year progress with Joodles. Empty days are hidden.")
    .supportedFamilies([.systemMedium, .systemLarge])
  }
}
