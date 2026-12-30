//
//  HeaderView.swift
//  Joodle
//
//  Created by Li Yuxuan on 10/8/25.
//

import SwiftUI

struct HeaderView: View {
  let highlightedEntry: DayEntry?
  let geometry: GeometryProxy
  let highlightedItem: DateItem?
  @Binding var selectedYear: Int
  let onSettingsAction: () -> Void
  let onShareAction: () -> Void

  var isInMoveMode: Bool = false
  /// When true, adds tutorial highlight anchors to interactive elements
  var tutorialMode: Bool = false
  /// False when the buttons live in a trailing rail instead of the header.
  var showsButtons: Bool = true
  /// If `true`, the tip that introduces moods may point at the mood switch.
  var showsMoodTip: Bool = false
  /// How mood view draws the highlighted day, `nil` in doodle view.
  var moodStyle: MoodDayStyle?

  private let drawingSize: CGFloat = 52.0

  private var dotColor: Color {
    if let moodStyle { return moodStyle.doodleColor }
    guard let highlightedItem else { return .textColor }
    let isHighlightedToday = Calendar.current.isDate(highlightedItem.date, inSameDayAs: Date())
    return isHighlightedToday ? .appAccent : .textColor
  }

  private var hasDrawing: Bool {
    guard let entry = highlightedEntry else { return false }
    return entry.drawingData != nil && !(entry.drawingData?.isEmpty ?? false)
  }

  var body: some View {
    VStack(spacing: 0) {
      // Extend to top edge of device
      Rectangle()
        .fill(Color.clear)
        .frame(height: geometry.safeAreaInsets.top)

      // Header content
      HStack {
        HStack(spacing: hasDrawing ? 12 : 6) {
          YearSelectorView(
            highlightedItem: highlightedItem,
            selectedYear: $selectedYear,
            showsMoods: moodStyle != nil
          )
          .lineLimit(1)
          .applyIf(tutorialMode) { view in
            view.tutorialHighlightAnchor(.yearSelector)
          }

          if let entry = highlightedEntry {
            if entry.drawingData != nil && !(entry.drawingData?.isEmpty ?? false) {
              // Create a layout placeholder that doesn't affect HStack height
              Rectangle()
                .fill(Color.clear)
                .frame(width: 36, height: 36)    // Small layout footprint
                .overlay(
                  DoodleCarouselCell(
                    entry: entry, doodles: entry.doodles, displaySize: drawingSize,
                    dotStyle: .present, accent: true, highlighted: false, scale: 1.0,
                    skipAppearAnimation: true, tint: moodStyle?.doodleColor
                  )
                  .frame(width: drawingSize, height: drawingSize)
                  .id(entry.dateString)
                  .transition(.identity)
                  .animation(.interactiveSpring, value: highlightedEntry)
                )
            } else if !entry.body.isEmpty {
              ZStack {
                // Dot
                Circle()
                  .fill(dotColor)
                  .frame(width: 12, height: 12)

                // Ring
                Circle()
                  .stroke(dotColor, lineWidth: 2)
                  .frame(width: 18, height: 18)
              }
              .frame(width: 36, height: 36)    // Match the layout footprint
              .animation(.interactiveSpring, value: highlightedEntry)
            }
          }
        }

        Spacer()

        // buttons
        if showsButtons {
          HeaderButtonsView(
            onSettingsAction: onSettingsAction,
            onShareAction: onShareAction,
            isInMoveMode: isInMoveMode,
            showsMoodTip: showsMoodTip
          )
        }
      }
      .padding(.horizontal, 20)
      .padding(.top, 20)
      .padding(.bottom, 50)
    }
    .background(
      ZStack {
        Rectangle().fill(.backgroundColor)    // blur layer

        LinearGradient(
          gradient: Gradient(stops: [
            .init(color: Color.black.opacity(1.0), location: 0.0),
            .init(color: Color.black.opacity(0.0), location: 0.4),
            .init(color: Color.black.opacity(0.0), location: 1.0),
          ]),
          startPoint: .bottom,
          endPoint: .top
        )
        .blendMode(.destinationOut)    // punch transparency into the blur
      }
        .compositingGroup()    // required for destinationOut to work
    )
    .ignoresSafeArea(edges: .top)
  }

}

// MARK: - View Extension for Conditional Modifier

extension View {
  @ViewBuilder
  func applyIf<Content: View>(_ condition: Bool, transform: (Self) -> Content) -> some View {
    if condition {
      transform(self)
    } else {
      self
    }
  }
}

#Preview {
  @Previewable @State var selectedYear = 2024

  GeometryReader { geometry in
    HeaderView(
      highlightedEntry: nil,
      geometry: geometry,
      highlightedItem: DateItem(id: "test", date: Date()),
      selectedYear: $selectedYear,
      onSettingsAction: {},
      onShareAction: {}
    )
  }
  .frame(height: 200)
  .modelContainer(for: [DayEntry.self, DayMood.self], inMemory: true)
}

#Preview("Tutorial Mode") {
  @Previewable @State var selectedYear = 2024

  GeometryReader { geometry in
    HeaderView(
      highlightedEntry: nil,
      geometry: geometry,
      highlightedItem: DateItem(id: "test", date: Date()),
      selectedYear: $selectedYear,
      onSettingsAction: {},
      onShareAction: {},
      tutorialMode: true
    )
  }
  .frame(height: 200)
  .modelContainer(for: [DayEntry.self, DayMood.self], inMemory: true)
}
