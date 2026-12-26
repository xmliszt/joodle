//
//  DayMarks.swift
//  Joodle
//

import SwiftUI

/// The outline of the selected day, or the underline of today where the outline's bottom edge would be.
struct DayMarks: View {
  /// If `false`, the day gets the underline.
  let outlined: Bool
  let side: CGFloat
  let scale: CGFloat

  static let lineWidth: CGFloat = 1.5
  static let cornerRadius: CGFloat = 12

  var body: some View {
    ZStack(alignment: .bottom) {
      if outlined {
        RoundedRectangle(cornerRadius: Self.cornerRadius * scale)
          .strokeBorder(Color.textColor, lineWidth: Self.lineWidth)
      } else {
        Color.clear
        Capsule()
          .fill(Color.textColor)
          .frame(width: 16, height: Self.lineWidth)
      }
    }
    .frame(width: side * scale, height: side * scale)
    .animation(.springFkingSatifying, value: scale)
    .allowsHitTesting(false)
  }
}
