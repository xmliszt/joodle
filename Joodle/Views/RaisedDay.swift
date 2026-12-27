//
//  RaisedDay.swift
//  Joodle
//

import SwiftUI

/// Raises the selected day above the calendar, and carries its square on to the next one.
struct RaisedDayLayer<Day: View>: View {
  /// The place of the selected day in the calendar, counted along the weeks.
  let index: Int?
  let columns: Int
  /// The distance between two days.
  let pitch: CGFloat
  @ViewBuilder let day: (_ index: Int) -> Day

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var raised: Raised?

  private struct Raised {
    var index: Int
    /// Stays the same while one square moves from day to day.
    var square = UUID()
  }

  var body: some View {
    GeometryReader { geometry in
      ZStack {
        if let raised {
          RaisedDay(offset: offset(of: raised.index)) {
            ZStack {
              day(raised.index)
                // Not the bare number, which is the id of a week to scroll to.
                .id("raised \(raised.index)")
                .transition(
                  // The old day is almost gone before the new one shows, so they never overlap clearly.
                  .asymmetric(
                    insertion: .scale(scale: 0.8).combined(with: .opacity).animation(.easeOut(duration: 0.18).delay(0.07)),
                    removal: .scale(scale: 0.8).combined(with: .opacity).animation(.easeOut(duration: 0.12))))
            }
          }
          .id(raised.square)
        }
      }
      .onAppear { raised = index.map { Raised(index: $0) } }
      .onChange(of: index) { raise(index, in: geometry) }
    }
  }

  private func offset(of index: Int) -> CGSize {
    CGSize(width: CGFloat(index % columns) * pitch, height: CGFloat(index / columns) * pitch)
  }

  private func raise(_ index: Int?, in geometry: GeometryProxy) {
    let moves = Self.squareMoves(
      from: raised.map { offset(of: $0.index).height }, to: index.map { offset(of: $0).height },
      viewport: geometry.bounds(of: .scrollView), pitch: pitch, reduceMotion: reduceMotion)
    if moves, let index {
      withAnimation(.spring(duration: 0.4, bounce: 0.1)) { raised?.index = index }
    } else {
      withAnimation(.springFkingSatifying) { raised = index.map { Raised(index: $0) } }
    }
  }

  /// Return whether the square moves between two heights in the calendar. It does not with Reduce Motion,
  /// without an old or a new day, or when either is so far away that it would fly across the screen.
  static func squareMoves(
    from old: CGFloat?, to new: CGFloat?, viewport: CGRect?, pitch: CGFloat, reduceMotion: Bool
  ) -> Bool {
    guard let old, let new, !reduceMotion else { return false }
    guard let viewport else { return true }
    return [old, new].allSatisfy {
      CalendarGridHelper.isRowNearViewport(
        viewport.offsetBy(dx: 0, dy: -$0), rowHeight: CalendarGridHelper.dotSize,
        spacing: pitch - CalendarGridHelper.dotSize)
    }
  }
}

/// A day lifted above the calendar on an outlined square that casts a shadow.
struct RaisedDay<Day: View>: View {
  /// The place of the day in the calendar.
  let offset: CGSize
  @ViewBuilder let day: Day

  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  var body: some View {
    day
      .transition(
        .modifier(
          active: DayRise(rise: 0, reduceMotion: reduceMotion, offset: offset),
          identity: DayRise(rise: 1, reduceMotion: reduceMotion, offset: offset)))
      .allowsHitTesting(false)
      .accessibilityHidden(true)
  }
}

/// The square under a day, and the day's way up from the calendar.
struct DayRise: ViewModifier {
  /// How far the day has risen, from 0 to 1.
  let rise: CGFloat
  let reduceMotion: Bool
  /// Applied here because a transition also wraps what comes after it.
  let offset: CGSize

  nonisolated static let magnification: CGFloat = 1.25
  /// The magnified doodle and a gap around it.
  nonisolated static let side: CGFloat = CalendarGridHelper.drawingSize * magnification + 12
  static let cornerRadius: CGFloat = 18
  static let lineWidth: CGFloat = 1.5

  func body(content: Content) -> some View {
    let shape = RoundedRectangle(cornerRadius: Self.cornerRadius, style: .circular)
    let height = reduceMotion ? 1 : rise
    content
      .scaleEffect(Self.magnification)
      .background {
        shape.fill(Color.backgroundColor)
          .shadow(color: .black.opacity(0.22 * height), radius: 12 * height, y: 8 * height)
          .overlay { shape.strokeBorder(Color.textColor, lineWidth: Self.lineWidth).opacity(height) }
          .frame(width: Self.side, height: Self.side)
      }
      // At first the doodle covers the one in the calendar, so that one seems to rise itself.
      .scaleEffect((1 + (Self.magnification - 1) * height) / Self.magnification)
      .opacity(reduceMotion ? rise : 1)
      .offset(offset)
  }
}
