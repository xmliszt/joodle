//
//  JoodleGridInteractionView.swift
//  Joodle
//
//  Used by both ContentView (real data) and InteractiveTutorialView (mock data).
//

import SwiftUI

// MARK: - Grid Interaction Callbacks

/// Callbacks for grid interaction events
struct GridInteractionCallbacks {
  /// Called when scrubbing starts
  var onScrubbingBegan: ((CGPoint) -> Void)?

  /// Called when scrubbing location changes
  var onScrubbingChanged: ((CGPoint) -> Void)?

  /// Called when scrubbing ends
  var onScrubbingEnded: ((CGPoint) -> Void)?

  /// Called when a tap occurs on the grid
  var onTap: ((CGPoint) -> Void)?

  init(
    onScrubbingBegan: ((CGPoint) -> Void)? = nil,
    onScrubbingChanged: ((CGPoint) -> Void)? = nil,
    onScrubbingEnded: ((CGPoint) -> Void)? = nil,
    onTap: ((CGPoint) -> Void)? = nil
  ) {
    self.onScrubbingBegan = onScrubbingBegan
    self.onScrubbingChanged = onScrubbingChanged
    self.onScrubbingEnded = onScrubbingEnded
    self.onTap = onTap
  }
}

// MARK: - Grid Interaction View

/// A reusable view component that wraps YearGridView with gesture handling.
struct JoodleGridInteractionView<DataProvider: JoodleDataProvider>: View {
  // MARK: - Properties

  /// The data provider (real or mock)
  @ObservedObject var dataProvider: DataProvider

  let entries: [DayEntry]

  /// The geometry proxy for coordinate calculations
  let geometry: GeometryProxy

  @Environment(\.layoutSpec) private var layoutSpec

  /// Binding to scrubbing state
  @Binding var isScrubbing: Bool

  /// The currently highlighted item ID (during scrubbing)
  let highlightedId: String?

  /// Callbacks for gesture events
  let callbacks: GridInteractionCallbacks

  /// Minimum press duration for scrubbing gesture
  let minimumPressDuration: Double

  /// Whether to allow hit testing on the gesture overlay
  let allowsHitTesting: Bool

  /// Optional overlay content (e.g., tutorial highlight anchor)
  let overlayContent: AnyView?

  /// Whether the grid is in move-drawing mode
  let isInMoveMode: Bool

  /// The source date string being moved (to highlight it differently)
  let moveSourceDateString: String?
  let moveSource: DayEntry.DrawingSlot?
  let selectedDoodleIndex: Int

  /// The moods behind mood view, `nil` where only doodle view exists.
  let calendarMoods: CalendarMoods?

  // MARK: - Initializer

  init(
    dataProvider: DataProvider,
    entries: [DayEntry],
    geometry: GeometryProxy,
    isScrubbing: Binding<Bool>,
    highlightedId: String?,
    callbacks: GridInteractionCallbacks,
    minimumPressDuration: Double = 0.1,
    allowsHitTesting: Bool = true,
    overlayContent: AnyView? = nil,
    isInMoveMode: Bool = false,
    moveSourceDateString: String? = nil,
    moveSource: DayEntry.DrawingSlot? = nil,
    selectedDoodleIndex: Int = 0,
    calendarMoods: CalendarMoods? = nil
  ) {
    self.dataProvider = dataProvider
    self.entries = entries
    self.geometry = geometry
    self._isScrubbing = isScrubbing
    self.highlightedId = highlightedId
    self.callbacks = callbacks
    self.minimumPressDuration = minimumPressDuration
    self.allowsHitTesting = allowsHitTesting
    self.overlayContent = overlayContent
    self.isInMoveMode = isInMoveMode
    self.moveSourceDateString = moveSourceDateString
    self.moveSource = moveSource
    self.selectedDoodleIndex = selectedDoodleIndex
    self.calendarMoods = calendarMoods
  }

  // MARK: - Computed Properties

  /// Grid side padding for this container, honoring the spec's width cap.
  private var gridHorizontalPadding: CGFloat {
    layoutSpec.gridHorizontalPadding(forContainerWidth: geometry.size.width)
  }

  private var itemsSpacing: CGFloat {
    CalendarGridHelper.calculateSpacing(
      containerWidth: geometry.size.width,
      horizontalPadding: gridHorizontalPadding,
      columns: CalendarGridHelper.columns
    )
  }

  private func selectedDayCenter() -> CGPoint? {
    guard let id = dataProvider.selectedDateItem?.id,
      let index = dataProvider.itemsInYear.firstIndex(where: { $0.id == id })
    else { return nil }
    let place = CalendarGridHelper.gridPosition(
      forItemIndex: index, columns: CalendarGridHelper.columns, year: dataProvider.selectedYear)
    let pitch = CalendarGridHelper.dotSize + itemsSpacing
    let radius = CalendarGridHelper.dotSize / 2
    return CGPoint(
      x: gridHorizontalPadding + CGFloat(place.col) * pitch + radius, y: CGFloat(place.row) * pitch + radius)
  }

  // MARK: - Body

  var body: some View {
    YearGridView(
      year: dataProvider.selectedYear,
      dotsSpacing: itemsSpacing,
      horizontalPadding: gridHorizontalPadding,
      items: dataProvider.itemsInYear,
      entries: entries,
      highlightedItemId: isScrubbing ? highlightedId : nil,
      selectedItemId: dataProvider.selectedDateItem?.id,
      isInMoveMode: isInMoveMode,
      moveSourceDateString: moveSourceDateString,
      moveSource: moveSource,
      selectedDoodleIndex: selectedDoodleIndex,
      calendarMoods: calendarMoods
    )
    .overlay(
      LongPressScrubRecognizer(
        isScrubbing: $isScrubbing,
        minimumPressDuration: minimumPressDuration,
        allowableMovement: 20,
        onBegan: { location in
          callbacks.onScrubbingBegan?(location)
        },
        onChanged: { location in
          callbacks.onScrubbingChanged?(location)
        },
        onEnded: { location in
          callbacks.onScrubbingEnded?(location)
        },
        onTap: { location in
          callbacks.onTap?(location)
        }
      )
      .allowsHitTesting(allowsHitTesting)
    )
    .overlay(
      Group {
        if let overlayContent = overlayContent {
          overlayContent
        }
      }
    )
    .modifier(MoodSheetClearance(dayCenter: selectedDayCenter))
  }
}
