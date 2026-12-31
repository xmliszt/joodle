//
//  CalendarGridHelper.swift
//  Joodle
//
//  Shared utilities for calendar grid layout calculations.
//

import Foundation
import SwiftUI

// MARK: - Constants

/// Start of week configuration: "sunday" or "monday"
/// Dynamically reads from UserPreferences to support user customization
var START_OF_WEEK: String {
    UserPreferences.shared.startOfWeek
}

// MARK: - Calendar Grid Helper

enum CalendarGridHelper {
  static let columns = 7
  static let dotSize: CGFloat = 6
  static let drawingSize: CGFloat = 48
  static let photoSide: CGFloat = 44
  /// How much larger a day's own square is than its doodle, room for today's line and gaps around it.
  static let dayPadding: CGFloat = 11

  static func initialScrollAnchor(for year: Int, today: Date = Date()) -> UnitPoint {
    let calendar = Calendar.current
    guard calendar.component(.year, from: today) == year,
      let day = calendar.ordinality(of: .day, in: .year, for: today),
      let days = calendar.range(of: .day, in: .year, for: today)?.count
    else { return .top }
    return UnitPoint(x: 0.5, y: CGFloat(day - 1) / CGFloat(days - 1))
  }

  // MARK: - Calendar Week Alignment

  /// Calculate the number of empty slots needed at the beginning of the grid
  /// to align the first day of the year with the correct weekday column.
  ///
  /// This is only applicable for calendar week view (7 days per row).
  ///
  /// - Parameters:
  ///   - year: The year to calculate for
  ///   - startOfWeek: The start of week preference ("sunday" or "monday")
  /// - Returns: Number of empty slots needed at the beginning
  ///
  /// Example: For 2025 with Sunday start:
  /// - January 1, 2025 is a Wednesday (weekday = 4)
  /// - Leading empty slots = 4 - 1 = 3 (for Sunday, Monday, Tuesday)
  /// - First row: [empty, empty, empty, Wed Jan 1, Thu Jan 2, Fri Jan 3, Sat Jan 4]
  static func leadingEmptySlots(for year: Int, startOfWeek: String = START_OF_WEEK) -> Int {
    let calendar = Calendar.current
    guard let startOfYear = calendar.date(from: DateComponents(year: year, month: 1, day: 1)) else {
      return 0
    }

    // weekday: 1 = Sunday, 2 = Monday, ..., 7 = Saturday
    let weekday = calendar.component(.weekday, from: startOfYear)

    if startOfWeek.lowercased() == "sunday" {
      // Sunday start: Sunday = column 0, Monday = column 1, ..., Saturday = column 6
      // offset = weekday - 1
      return weekday - 1
    } else {
      // Monday start: Monday = column 0, ..., Sunday = column 6
      // If weekday is Sunday (1), offset = 6 (Sunday is last day of week)
      // If weekday is Monday (2), offset = 0
      // Formula: (weekday - 2 + 7) % 7
      return (weekday - 2 + 7) % 7
    }
  }

  // MARK: - Grid Spacing Calculation

  static func calculateSpacing(
    containerWidth: CGFloat,
    horizontalPadding: CGFloat,
    columns: Int
  ) -> CGFloat {
    let gridWidth = containerWidth - (2 * horizontalPadding)
    let totalDotsWidth = dotSize * CGFloat(columns)
    let availableSpace = gridWidth - totalDotsWidth
    let spacing = availableSpace / CGFloat(max(columns - 1, 1))

    return max(4, spacing)
  }

  /// Return the side of the square around a day that is its own. It leaves a
  /// point to the doodles of the days around it, and is no larger than a doodle
  /// and today's line need. In a grid so narrow that doodles overlap, it keeps
  /// today's doodle readable.
  static func daySide(spacing: CGFloat) -> CGFloat {
    let pitch = dotSize + spacing
    return min(drawingSize + dayPadding, max(40, 2 * (pitch - drawingSize / 2 - 1)))
  }

  // MARK: - Grid Position Calculations

  /// Convert an item index to grid row and column, accounting for leading empty slots.
  ///
  /// - Parameters:
  ///   - itemIndex: The index of the item in the items array (0-based)
  ///   - columns: Dots per row
  ///   - year: The year being displayed (for calendar alignment calculation)
  /// - Returns: A tuple of (row, column) in the grid
  static func gridPosition(
    forItemIndex itemIndex: Int,
    columns: Int,
    year: Int
  ) -> (row: Int, col: Int) {
    let leadingOffset = leadingEmptySlots(for: year)
    let virtualIndex = itemIndex + leadingOffset
    let row = virtualIndex / columns
    let col = virtualIndex % columns
    return (row, col)
  }

  /// Convert a grid position (row, column) to an item index, accounting for leading empty slots.
  ///
  /// - Parameters:
  ///   - row: The row in the grid (0-based)
  ///   - col: The column in the grid (0-based)
  ///   - columns: Dots per row
  ///   - year: The year being displayed (for calendar alignment calculation)
  /// - Returns: The item index, or nil if the position is in an empty leading slot
  static func itemIndex(
    forRow row: Int,
    col: Int,
    columns: Int,
    year: Int
  ) -> Int? {
    let leadingOffset = leadingEmptySlots(for: year)
    let virtualIndex = row * columns + col

    // Convert virtual index to actual item index
    let itemIndex = virtualIndex - leadingOffset

    // Return nil if position is in leading empty slots
    guard itemIndex >= 0 else { return nil }
    return itemIndex
  }

  /// Calculate the total number of rows needed for the grid, including leading empty slots.
  ///
  /// - Parameters:
  ///   - itemCount: The number of items in the grid
  ///   - columns: Dots per row
  ///   - year: The year being displayed (for calendar alignment calculation)
  /// - Returns: The total number of rows
  static func totalRows(
    forItemCount itemCount: Int,
    columns: Int,
    year: Int
  ) -> Int {
    let leadingOffset = leadingEmptySlots(for: year)
    let totalVirtualItems = leadingOffset + itemCount
    return (totalVirtualItems + columns - 1) / columns
  }

  static func isRowNearViewport(_ viewport: CGRect, rowHeight: CGFloat, spacing: CGFloat) -> Bool {
    let margin = 3 * (spacing + dotSize)
    return viewport.minY <= rowHeight + margin && viewport.maxY >= -margin
  }

  // MARK: - Hit Testing

  /// Parameters needed for hit testing calculations
  struct HitTestParameters {
    let containerWidth: CGFloat
    let horizontalPadding: CGFloat
    let columns: Int
    let year: Int
    let itemCount: Int
    /// Location adjusted for grid coordinate space (x adjusted for padding, y adjusted for dot centering)
    let adjustedLocation: CGPoint
  }

  /// Find the item index at a given location in the grid.
  ///
  /// - Parameter params: The hit test parameters
  /// - Returns: The item index at the location, or nil if outside bounds or in empty slot
  static func itemIndex(at params: HitTestParameters) -> Int? {
    let spacing = calculateSpacing(
      containerWidth: params.containerWidth,
      horizontalPadding: params.horizontalPadding,
      columns: params.columns)

    let pitch = dotSize + spacing
    let row = Int(floor(params.adjustedLocation.y / pitch))
    let col = Int(floor((params.adjustedLocation.x + spacing / 2) / pitch))
    guard row >= 0, (0..<params.columns).contains(col) else { return nil }

    // Get item index accounting for leading empty slots
    guard let index = itemIndex(
      forRow: row, col: col, columns: params.columns, year: params.year),
          index < params.itemCount
    else {
      return nil
    }

    return index
  }

  /// Adjust a touch location to the grid's coordinate space.
  ///
  /// - Parameters:
  ///   - location: The original touch location
  ///   - containerWidth: The container width for spacing calculation
  ///   - horizontalPadding: Side padding of the grid inside the container
  ///   - columns: Dots per row
  ///   - horizontalPaddingAdjustment: Whether to adjust for horizontal padding (depends on coordinate space)
  /// - Returns: The adjusted location suitable for hit testing
  static func adjustLocationForHitTesting(
    _ location: CGPoint,
    containerWidth: CGFloat,
    horizontalPadding: CGFloat,
    columns: Int,
    horizontalPaddingAdjustment: Bool = true
  ) -> CGPoint {
    let spacing = calculateSpacing(
      containerWidth: containerWidth, horizontalPadding: horizontalPadding,
      columns: columns)

    let adjustedX = horizontalPaddingAdjustment ? location.x - horizontalPadding : location.x
    // Account for dot centering: half spacing + half dot size
    let adjustedY = location.y + (spacing / 2) + (dotSize / 2)

    return CGPoint(x: adjustedX, y: adjustedY)
  }

  // MARK: - Convenience Methods

  /// Get the item ID at a location in the grid.
  ///
  /// - Parameters:
  ///   - location: The touch location (in grid coordinate space, before adjustment)
  ///   - containerWidth: The container width
  ///   - horizontalPadding: Side padding of the grid inside the container
  ///   - columns: Dots per row
  ///   - year: The year being displayed
  ///   - items: The array of DateItems
  ///   - horizontalPaddingAdjustment: Whether to adjust for horizontal padding
  /// - Returns: The item ID at the location, or nil if outside bounds
  static func itemId(
    at location: CGPoint,
    containerWidth: CGFloat,
    horizontalPadding: CGFloat,
    columns: Int,
    year: Int,
    items: [DateItem],
    horizontalPaddingAdjustment: Bool = true
  ) -> String? {
    let adjustedLocation = adjustLocationForHitTesting(
      location,
      containerWidth: containerWidth,
      horizontalPadding: horizontalPadding,
      columns: columns,
      horizontalPaddingAdjustment: horizontalPaddingAdjustment
    )

    let params = HitTestParameters(
      containerWidth: containerWidth,
      horizontalPadding: horizontalPadding,
      columns: columns,
      year: year,
      itemCount: items.count,
      adjustedLocation: adjustedLocation
    )

    guard let index = itemIndex(at: params) else { return nil }
    return items[index].id
  }
}
