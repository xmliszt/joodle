//
//  DayLens.swift
//  Joodle
//

import SwiftUI

/// A small magnifying glass over the selected day. It shows the calendar around
/// the day larger, and bends it along the edge as thick glass does.
struct DayLens<Day: View>: View {
  /// The distance between two days.
  let pitch: CGFloat
  /// The place of the selected day in the calendar.
  let offset: CGSize
  /// The day this many columns and rows from the selected one.
  @ViewBuilder let day: (_ column: Int, _ row: Int) -> Day

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
  @Environment(\.colorSchemeContrast) private var contrast

  /// If `true`, the lens shows only its own day, and does not bend.
  private var isPlain: Bool { reduceTransparency || contrast == .increased }

  var body: some View {
    ZStack {
      Color.backgroundColor
      ZStack {
        ForEach(isPlain ? 0..<1 : -1..<2, id: \.self) { row in
          ForEach(isPlain ? 0..<1 : -1..<2, id: \.self) { column in
            day(column, row).offset(x: CGFloat(column) * pitch, y: CGFloat(row) * pitch)
          }
        }
      }
      .scaleEffect(LensGlass.magnification)
    }
    .frame(width: LensGlass.pictureSide, height: LensGlass.pictureSide)
    .transition(
      .modifier(
        active: LensGlass(rise: 0, bends: !isPlain, reduceMotion: reduceMotion, offset: offset),
        identity: LensGlass(rise: 1, bends: !isPlain, reduceMotion: reduceMotion, offset: offset)))
    .allowsHitTesting(false)
    .accessibilityHidden(true)
  }
}

/// The glass over a picture of the calendar.
struct LensGlass: ViewModifier, Animatable {
  /// How far the lens has risen from the calendar, from 0 to 1.
  var rise: CGFloat
  let bends: Bool
  let reduceMotion: Bool
  /// Applied here because a transition also wraps what comes after it.
  let offset: CGSize

  static let magnification: CGFloat = 1.2
  /// A magnified doodle, and room for most of the bent edge around it.
  static let side: CGFloat = CalendarGridHelper.drawingSize * magnification + 22
  static let cornerRadius: CGFloat = 18
  static let lineWidth: CGFloat = 1.5
  /// The width of the edge that bends.
  static let band: CGFloat = 13
  /// How much further out the glass shows at its rim.
  static let bend: CGFloat = 24
  /// The share of the bend by which red and blue lie apart from green.
  static let fringe: CGFloat = 0.045
  /// The square and all that the bend reaches outside it.
  static let pictureSide: CGFloat = side + 2 * reach
  private static let reach = bend * (1 + fringe) + 1

  var animatableData: CGFloat {
    get { rise }
    set { rise = newValue }
  }

  func body(content: Content) -> some View {
    let shape = RoundedRectangle(cornerRadius: Self.cornerRadius, style: .circular)
    let height = reduceMotion ? 1 : rise
    return content
      // Without this, a picture in grays only gets no color fringes.
      .compositingGroup()
      .layerEffect(
        ShaderLibrary.dayLens(
          .float2(Self.pictureSide / 2, Self.pictureSide / 2), .float(Self.side), .float(Self.cornerRadius),
          .float(Self.band), .float(bends ? Self.bend * height : 0), .float(Self.fringe)),
        maxSampleOffset: CGSize(width: Self.reach, height: Self.reach))
      .background {
        shape.fill(Color.backgroundColor)
          .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
          .frame(width: Self.side - 1, height: Self.side - 1)
      }
      .overlay {
        shape.strokeBorder(Color.textColor, lineWidth: Self.lineWidth)
          .frame(width: Self.side, height: Self.side)
      }
      // At this size the picture lies exactly over the calendar it shows.
      .scaleEffect((1 + (Self.magnification - 1) * height) / Self.magnification)
      .opacity(rise)
      .frame(width: CalendarGridHelper.dotSize, height: CalendarGridHelper.dotSize)
      .offset(offset)
  }
}
