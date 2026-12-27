//
//  YearSelectorView.swift
//  Joodle
//
//  Created by Li Yuxuan on 10/8/25.
//

import SwiftUI
import SwiftData

struct YearSelectorView: View {
  @State private var earliestYear: Int = Calendar.current.component(.year, from: Date())

  let highlightedItem: DateItem?
  @Binding var selectedYear: Int
  /// If `true`, today is not drawn in the accent color, because color only means mood.
  var showsMoods: Bool = false

  private var availableYears: [Int] {
    let currentYear = Calendar.current.component(.year, from: Date())
    // Create range from earliest year to current year + 1
    let endYear = currentYear + 1
    // Ensure earliestYear is not in the future relative to currentYear (sanity check)
    let startYear = min(earliestYear, currentYear)
    return Array(startYear...endYear)
  }

  private var headerText: String {
    guard let highlightedItem else { return String(selectedYear) }
    let isHighlightedToday = Calendar.current.isDate(highlightedItem.date, inSameDayAs: Date())
    return isHighlightedToday ? "Today": getFormattedDate(highlightedItem.date)
  }

  private var headerColor: Color {
    guard let highlightedItem else { return .textColor }
    let isHighlightedToday = Calendar.current.isDate(highlightedItem.date, inSameDayAs: Date())
    return isHighlightedToday && !showsMoods ? .appAccent : .textColor
  }

  var body: some View {
    Menu {
      ForEach(availableYears, id: \.self) { year in
        Button(String(year)) {
          let previousYear = selectedYear
          withAnimation(.easeInOut(duration: 0.3)) {
            selectedYear = year
          }
          // Track year change
          if year != previousYear {
            AnalyticsManager.shared.trackCalendarYearNavigated(to: year, from: previousYear)
          }
        }
      }
    } label: {
      HStack(spacing: 4) {
        Text(headerText)
          .font(.appTitle(weight: .bold))
          .foregroundColor(headerColor)
          .lineLimit(1)
          .minimumScaleFactor(0.8)
      }
    }
    .menuStyle(.borderlessButton)
    .tracksEarliestYear($earliestYear)
  }

  // MARK: - Helper Methods

  /// Return the first year that has an entry or a mood.
  static func earliestYear(in context: ModelContext) throws -> Int? {
    var descriptor = FetchDescriptor<DayEntry>(
      sortBy: [SortDescriptor(\.createdAt, order: .forward)]
    )
    descriptor.fetchLimit = 1
    let entryYears = try context.fetch(descriptor).map { Calendar.current.component(.year, from: $0.createdAt) }
    let moodYears = DayMood.newestByDate(try context.fetch(FetchDescriptor<DayMood>())).values
      .filter { $0.mood != nil }
      .compactMap { CalendarDate(dateString: $0.dateString)?.year }
    return (entryYears + moodYears).min()
  }

  private func getFormattedDate(_ date: Date) -> String {
    let style = Date.FormatStyle().month(.abbreviated).day()
    return date.formatted(style)
  }
}

/// A view of its own, so that the year menu, which renders on every scrub step,
/// does not read the moods each time.
private struct EarliestYearReader: View {
  @Binding var year: Int
  @Environment(\.modelContext) private var modelContext

  var body: some View {
    Color.clear
      .onAppear(perform: read)
      .onMoodsChange(perform: read)
  }

  private func read() {
    do {
      if let earliestYear = try YearSelectorView.earliestYear(in: modelContext) {
        year = min(year, earliestYear)
      }
    } catch {
      print("Failed to fetch earliest year: \(error)")
    }
  }
}

extension View {
  /// Lower `year` to the first year that has an entry or a mood, also when a mood
  /// arrives while the view is on screen. It never rises, because the view may be
  /// showing the year whose last mood was just cleared.
  func tracksEarliestYear(_ year: Binding<Int>) -> some View {
    background(EarliestYearReader(year: year))
  }
}

#Preview("With Sample Data") {
  @Previewable @State var selectedYear = 2024

  let container = {
    let config = ModelConfiguration(isStoredInMemoryOnly: true)
    let container = try! ModelContainer(for: DayEntry.self, DayMood.self, configurations: config)

    // Add sample entries spanning multiple years
    container.mainContext.insert(DayEntry(body: "Started my journal in 2022!", createdAt: Calendar.current.date(from: DateComponents(year: 2022, month: 3, day: 15))!))
    container.mainContext.insert(DayEntry(body: "Great day in 2023", createdAt: Calendar.current.date(from: DateComponents(year: 2023, month: 6, day: 20))!))
    container.mainContext.insert(DayEntry(body: "Another entry in 2023", createdAt: Calendar.current.date(from: DateComponents(year: 2023, month: 8, day: 10))!))
    container.mainContext.insert(DayEntry(body: "Current year entry", createdAt: Calendar.current.date(from: DateComponents(year: 2024, month: 1, day: 5))!))

    return container
  }()

  YearSelectorView(
    highlightedItem: nil,
    selectedYear: $selectedYear
  )
  .modelContainer(container)
  .padding()
}

#Preview("Empty State") {
  @Previewable @State var selectedYear = 2024

  YearSelectorView(
    highlightedItem: nil,
    selectedYear: $selectedYear
  )
  .modelContainer(for: [DayEntry.self, DayMood.self], inMemory: true)
  .padding()
}

