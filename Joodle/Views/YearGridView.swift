//
//  YearGridView.swift
//  Joodle
//
//  Created by Li Yuxuan on 11/8/25.
//

import SwiftUI

// MARK: - Constants
let MAX_SCALE: CGFloat = 1.5
let MAX_SCALE_DISTANCE: CGFloat = 2.5

struct DateItem: Identifiable, Equatable {
  var id: String
  var date: Date
}

struct YearGridView: View {

  // MARK: Environment
  @Environment(\.userPreferences) private var userPreferences
  @Environment(\.locale) private var locale

  // MARK: Params
  /// The year to display
  let year: Int
  /// The spacing between dots
  let dotsSpacing: CGFloat
  /// Side padding of the grid inside its container (`LayoutSpec.gridHorizontalPadding(forContainerWidth:)`)
  let horizontalPadding: CGFloat
  private let columns = CalendarGridHelper.columns
  /// The items to display in the grid
  let items: [DateItem]
  /// The entries to display in the grid
  let entries: [DayEntry]
  /// The id of the highlighted item
  let highlightedItemId: String?
  /// The id of the selected item
  let selectedItemId: String?
  /// Whether we're in move-drawing mode
  let isInMoveMode: Bool
  /// The source date string for the drawing being moved
  let moveSourceDateString: String?
  /// The moods behind mood view, `nil` where only doodle view exists.
  var calendarMoods: CalendarMoods?

  // MARK: Animation State
  /// Tracks whether the entry animation has completed
  @State private var hasAnimated = false

  /// Calculate the number of empty slots needed at the beginning of the grid
  /// to align the first day of the year with the correct weekday column
  private var leadingEmptySlots: Int {
    return CalendarGridHelper.leadingEmptySlots(for: year, startOfWeek: userPreferences.startOfWeek)
  }

  /// Localized very-short weekday labels, reordered for the user's start-of-week.
  /// `veryShortWeekdaySymbols` is always Sunday-first, so the Monday variant
  /// rotates Sunday to the end. Uses the app's locale so it follows the in-app
  /// language override, matching the widgets.
  private var weekdayLabels: [String] {
    var calendar = Calendar.current
    calendar.locale = locale
    let symbols = calendar.veryShortWeekdaySymbols
    return userPreferences.startOfWeek.lowercased() == "monday"
      ? Array(symbols[1...]) + [symbols[0]]
      : symbols
  }

  // MARK: View
  var body: some View {
    let entriesByDateKey = DayEntry.entriesByDate(entries)
    let today = Calendar.current.startOfDay(for: Date())
    let todayDate = CalendarDate.from(today)

    // Find the index of the highlighted item for distance calculation
    let highlightedIndex = items.firstIndex { $0.id == highlightedItemId }

    // Calculate leading offset for calendar week alignment
    let leadingOffset = leadingEmptySlots
    let totalVirtualItems = leadingOffset + items.count

    // Adjust highlighted index to account for leading offset (computed once)
    let adjustedHighlightedIndex = highlightedIndex.map { $0 + leadingOffset }

    let outlineSide = CalendarGridHelper.outlineSide(spacing: dotsSpacing)

    // Split into rows accounting for leading empty slots
    let rows: [(virtualStart: Int, count: Int)] = stride(from: 0, to: totalVirtualItems, by: columns).map { rowStart in
      (rowStart, min(columns, totalVirtualItems - rowStart))
    }

    VStack(spacing: dotsSpacing) {
      ForEach(Array(rows.enumerated()), id: \.offset) { rowIndex, rowInfo in
        // Coloring every row at once takes longer than a frame.
        YearGridRow(spacing: dotsSpacing, calendarMoods: calendarMoods, delayFrames: rowIndex % 3) { moodsByDate in
          ForEach(0..<rowInfo.count, id: \.self) { colIndex in
            let virtualIndex = rowInfo.virtualStart + colIndex
            let isEmptySlot = virtualIndex < leadingOffset
            let itemIndex = isEmptySlot ? 0 : virtualIndex - leadingOffset
            let item: DateItem? = isEmptySlot ? nil : items[itemIndex]

            if let item = item {
              // Pre-compute all cell state to pass to equatable cell view
              let calendarDate = CalendarDate.from(item.date)
              let dateString = calendarDate.dateString
              let dotStyle = getDotStyle(for: item.date, todayStart: today)
              let entry = entriesByDateKey[dateString]
              let hasEntry = entry?.body.isEmpty == false
              let hasDrawing = entry?.drawingData?.isEmpty == false
              let isHighlighted = highlightedItemId == item.id
              let isSelected = selectedItemId == item.id
              let scale = calculateScale(
                currentIndex: virtualIndex,
                highlightedIndex: adjustedHighlightedIndex,
                dotsPerRow: columns,
                isEmpty: entry == nil
              )
              let hashValue = item.id.hashValue.magnitude
              let animationDelay = Double(hashValue % 500) / 1000.0
              let isSourceDate = isInMoveMode && moveSourceDateString == dateString
              let isAvailableForMove = isInMoveMode && !isSourceDate && (entry?.canAddDoodle ?? true)
              let month = calendarDate.month
              let moodStyle = moodsByDate.map {
                MoodDayStyle(date: calendarDate, today: todayDate, moodsByDate: $0)
              }

              YearGridDotCell(
                dotStyle: dotStyle,
                hasEntry: hasEntry,
                hasDrawing: hasDrawing,
                entry: entry,
                entryID: entry.map(ObjectIdentifier.init),
                isHighlighted: isHighlighted,
                isSelected: isSelected,
                scale: scale,
                hasAnimated: hasAnimated,
                animationDelay: animationDelay,
                isInMoveMode: isInMoveMode,
                isAvailableForMove: isAvailableForMove,
                isSourceDate: isSourceDate,
                month: month,
                outlineSide: outlineSide,
                moodStyle: moodStyle
              )
              .equatable()
              .id(item.id)
            } else {
              // Empty slot - render invisible spacer
              Color.clear
                .frame(width: CalendarGridHelper.dotSize, height: CalendarGridHelper.dotSize)
            }
          }
        }
        .id(rowIndex)
      }
    }
    .padding(
      .init(
        top: 0, leading: horizontalPadding,
        bottom: horizontalPadding,
        trailing: horizontalPadding)
    )
    .frame(maxWidth: .infinity, alignment: .top)
    .overlay(alignment: .top) {
      let labels = weekdayLabels
      HStack(alignment: .center, spacing: dotsSpacing) {
        ForEach(0..<columns, id: \.self) { index in
          Color.clear
            .frame(width: CalendarGridHelper.dotSize, height: CalendarGridHelper.dotSize)
            .overlay {
              Text(labels[index])
                .font(.appFont(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
                .fixedSize()
            }
        }
      }
      .frame(maxWidth: .infinity, alignment: .leading)
      .padding(.leading, horizontalPadding)
      .offset(y: -(dotsSpacing + 10))
    }
    .onAppear {
      // Trigger initial animation
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
        hasAnimated = true
      }
    }
  }

  // MARK: Functions
  private func getDotStyle(for date: Date, todayStart: Date) -> DotStyle {
    if date < todayStart {
      return .past
    } else if Calendar.current.isDate(date, inSameDayAs: todayStart) {
      return .present
    }
    return .future
  }

  /// Calculate scale for a dot based on its distance from the highlighted dot
  private func calculateScale(currentIndex: Int, highlightedIndex: Int?, dotsPerRow: Int, isEmpty: Bool) -> CGFloat
  {
    // If no highlighted dot, return default scale
    guard let highlightedIndex = highlightedIndex else {
      return 1.0
    }

    // Calculate row and column for both dots
    let currentRow = currentIndex / dotsPerRow
    let currentCol = currentIndex % dotsPerRow
    let highlightedRow = highlightedIndex / dotsPerRow
    let highlightedCol = highlightedIndex % dotsPerRow

    // Calculate distance
    let rowDiff = abs(currentRow - highlightedRow)
    let colDiff = abs(currentCol - highlightedCol)

    // Calculate distance with diagonal penalty
    // Adjacent dots (horizontal/vertical) = 1.0
    // Diagonal dots = 1.5 (sqrt(2) ≈ 1.414, rounded to 1.5 for smoother effect)
    let distance: CGFloat
    if rowDiff == 0 && colDiff == 0 {
      // Center dot
      distance = 0
    } else if rowDiff == 0 || colDiff == 0 {
      // Same row or column (horizontal/vertical)
      distance = CGFloat(max(rowDiff, colDiff))
    } else {
      // Diagonal - use the larger diff plus 0.5 per diagonal step
      distance = CGFloat(max(rowDiff, colDiff)) + CGFloat(min(rowDiff, colDiff)) * 0.5
    }

    // Apply decay effect
    if distance > MAX_SCALE_DISTANCE {
      return 1.0
    }

    // Linear interpolation from MAX_SCALE at distance 0 to 1.0 at MAX_SCALE_DISTANCE
    let scaleFactor = 1.0 - (distance / MAX_SCALE_DISTANCE)

    // If it is non-drawing dot view, we magnify the scale effect
    return (1.0 + (MAX_SCALE - 1.0) * scaleFactor) * (
      isEmpty ? 1.5 : 1
    )
  }
}

private struct YearGridRow<Cells: View>: View {
  let spacing: CGFloat
  let calendarMoods: CalendarMoods?
  let delayFrames: Int
  /// The days, given each day's mood in mood view and `nil` in doodle view.
  @ViewBuilder let cells: ([String: Mood]?) -> Cells
  @State private var isNearViewport = false

  var body: some View {
    Color.clear
      .frame(height: CalendarGridHelper.dotSize)
      .overlay(alignment: .leading) {
        if isNearViewport {
          MoodViewReader(calendarMoods: calendarMoods, delayFrames: delayFrames) { moodsByDate in
            HStack(alignment: .top, spacing: spacing) { cells(moodsByDate) }
          }
        }
      }
      .onGeometryChange(for: Bool.self) { geometry in
        guard let viewport = geometry.bounds(of: .scrollView) else { return true }
        return CalendarGridHelper.isRowNearViewport(viewport, rowHeight: geometry.size.height, spacing: spacing)
      } action: { isNearViewport = $0 }
  }
}

// MARK: - Equatable Cell View

struct YearGridDotCell: View, Equatable {
  let dotStyle: DotStyle
  let hasEntry: Bool
  let hasDrawing: Bool
  let entry: DayEntry?
  let entryID: ObjectIdentifier?
  let isHighlighted: Bool
  let isSelected: Bool
  let scale: CGFloat
  let hasAnimated: Bool
  let animationDelay: Double
  let isInMoveMode: Bool
  let isAvailableForMove: Bool
  let isSourceDate: Bool
  let month: Int
  let outlineSide: CGFloat
  /// How mood view draws the day, `nil` in doodle view.
  let moodStyle: MoodDayStyle?

  nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.entryID == rhs.entryID &&
    lhs.isHighlighted == rhs.isHighlighted &&
    lhs.isSelected == rhs.isSelected &&
    lhs.scale == rhs.scale &&
    lhs.hasAnimated == rhs.hasAnimated &&
    lhs.hasEntry == rhs.hasEntry &&
    lhs.hasDrawing == rhs.hasDrawing &&
    lhs.dotStyle == rhs.dotStyle &&
    lhs.isInMoveMode == rhs.isInMoveMode &&
    lhs.isAvailableForMove == rhs.isAvailableForMove &&
    lhs.isSourceDate == rhs.isSourceDate &&
    lhs.month == rhs.month &&
    lhs.outlineSide == rhs.outlineSide &&
    lhs.moodStyle == rhs.moodStyle
  }

  private var isMarked: Bool { isHighlighted || isSelected }
  /// If `true`, the day gets an outline. While a doodle is moved, the accent color marks the day instead.
  private var isOutlined: Bool { isMarked && !isInMoveMode }
  private var isUnderlined: Bool { moodStyle?.isToday == true }

  /// The doodle's size, smaller where it would touch the day's own outline or underline.
  var doodleSide: CGFloat {
    let room = if isOutlined {
      outlineSide - CalendarGridHelper.outlinePadding
    } else if isUnderlined {
      // The underline and a gap as high, on both sides to keep the doodle centered.
      outlineSide - 4 * DayMarks.lineWidth
    } else {
      CalendarGridHelper.drawingSize
    }
    return min(room, CalendarGridHelper.drawingSize)
  }

  var body: some View {
    day.overlay {
      if isOutlined || isUnderlined {
        DayMarks(outlined: isOutlined, side: outlineSide, scale: hasDrawing ? scale : 1)
      }
    }
  }

  @ViewBuilder
  private var day: some View {
    if hasDrawing {
      // Show drawing instead of dot with specific frame sizes
      // Use thumbnail for performance optimization. Multi-doodle days cross-fade
      // through their doodles; single-doodle days render one static drawing.
      DoodleCarouselCell(
        entry: entry,
        doodles: entry?.doodles ?? [],
        displaySize: CalendarGridHelper.drawingSize,
        dotStyle: isInMoveMode && !isSourceDate ? .past : dotStyle,
        accent: false,
        highlighted: isMarked && isInMoveMode,
        scale: scale * doodleSide / CalendarGridHelper.drawingSize,
        skipAppearAnimation: hasAnimated,
        tint: moodStyle?.color
      )
      .frame(width: CalendarGridHelper.dotSize, height: CalendarGridHelper.dotSize)
      // Jelly bounce animation from bottom for drawings
      .offset(y: hasAnimated ? 0 : 50)
      .scaleEffect(
        x: hasAnimated ? 1.0 : 0.1,
        y: hasAnimated ? 1.0 : 0.1,
        anchor: .bottom
      )
      .opacity(hasAnimated ? 1.0 : 0.0)
      .animation(
        .spring(
          response: 0.4,
          dampingFraction: 0.35,
          blendDuration: 0
        )
        .delay(animationDelay),
        value: hasAnimated
      )
      .opacity(isInMoveMode ? ((isSourceDate || isAvailableForMove) ? 1.0 : 0.3) : 1.0)
    } else {
      // Show regular dot
      DotView(
        size: CalendarGridHelper.dotSize,
        highlighted: isMarked && isInMoveMode,
        withEntry: hasEntry,
        dotStyle: dotStyle,
        scale: scale,
        isAvailableForMove: isAvailableForMove,
        month: month,
        tint: moodStyle?.color
      )
      .frame(width: CalendarGridHelper.dotSize, height: CalendarGridHelper.dotSize)
    }
  }
}

#Preview {
  let calendar = Calendar.current
  let currentYear = calendar.component(.year, from: Date())

  // Generate sample items for the year
  let startOfYear = calendar.date(from: DateComponents(year: currentYear, month: 1, day: 1))!
  let daysInYear = calendar.dateInterval(of: .year, for: Date())!.duration / (24 * 60 * 60)
  let sampleItems = (0..<Int(daysInYear)).map { dayOffset in
    let date = calendar.date(byAdding: .day, value: dayOffset, to: startOfYear)!
    return DateItem(
      id: "\(Int(date.timeIntervalSince1970))",
      date: date
    )
  }

  // Generate sample entries with some having text and some having drawings
  let sampleEntries: [DayEntry] = {
    var entries: [DayEntry] = []

    // Add entries for random past days
    for dayOffset in [5, 12, 18, 23, 30, 45, 52, 67, 89, 100, 125, 150, 180, 200, 234, 267, 290] {
      if dayOffset < Int(daysInYear) {
        let date = calendar.date(byAdding: .day, value: dayOffset, to: startOfYear)!

        // Some entries have text
        if dayOffset % 3 == 0 {
          entries.append(
            DayEntry(
              body: "Sample entry for day \(dayOffset)",
              createdAt: date,
              drawingData: nil
            ))
        }
        // Some entries have drawings (mock with non-empty data)
        else if dayOffset % 3 == 1 {
          entries.append(
            DayEntry(
              body: "",
              createdAt: date,
              drawingData: Data([0x01, 0x02, 0x03])  // Mock drawing data
            ))
        }
        // Some have both
        else {
          entries.append(
            DayEntry(
              body: "Entry with drawing",
              createdAt: date,
              drawingData: Data([0x01, 0x02, 0x03])
            ))
        }
      }
    }

    return entries
  }()

  ScrollView {
    VStack {
      YearGridView(
        year: currentYear,
        dotsSpacing: 25,
        horizontalPadding: 40,
        items: sampleItems,
        entries: sampleEntries,
        highlightedItemId: nil,
        selectedItemId: nil,
        isInMoveMode: false,
        moveSourceDateString: nil
      )
    }
  }
}
