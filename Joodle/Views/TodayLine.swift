//
//  TodayLine.swift
//  Joodle
//

import SwiftUI

/// The line under today in mood view.
struct TodayLine: View {
  /// The side of the square whose bottom edge the line lies on.
  let side: CGFloat
  let scale: CGFloat

  static let height: CGFloat = 1.5

  var body: some View {
    Capsule()
      .fill(Color.textColor)
      .frame(width: 16, height: Self.height)
      .frame(width: side * scale, height: side * scale, alignment: .bottom)
      .animation(.springFkingSatifying, value: scale)
      .allowsHitTesting(false)
  }
}
