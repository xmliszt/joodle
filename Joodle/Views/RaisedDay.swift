//
//  RaisedDay.swift
//  Joodle
//

import SwiftUI

/// The selected day, lifted above the calendar on an outlined square that casts a shadow.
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

  static let magnification: CGFloat = 1.25
  /// The magnified doodle and a gap around it.
  static let side: CGFloat = CalendarGridHelper.drawingSize * magnification + 12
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
      // At first the doodle hides the one in the calendar exactly, so that one seems to rise itself.
      .scaleEffect((1 + (Self.magnification - 1) * height) / Self.magnification)
      .opacity(reduceMotion ? rise : 1)
      .offset(offset)
  }
}
