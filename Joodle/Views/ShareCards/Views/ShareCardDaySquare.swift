//
//  ShareCardDaySquare.swift
//  Joodle
//

import SwiftUI

/// The rounded square of a Day share card, with the day's doodle or mood.
struct ShareCardDaySquare: View {
  let entry: DayEntry?
  let date: Date
  let highResDrawing: UIImage?
  let size: CGFloat
  let scale: CGFloat
  /// The moods to show, or `nil` for a plain doodle.
  let moods: WidgetMoods?

  var body: some View {
    Group {
      if let moods {
        ShareCardMoodCell(
          moods: moods, date: date, entry: entry, highResDrawing: highResDrawing, size: size, scale: scale,
          border: .day
        )
        .frame(width: size * scale, height: size * scale)
      } else {
        DrawingPreviewView(entry: entry, highResDrawing: highResDrawing, size: size, scale: scale)
      }
    }
    .background(
      RoundedRectangle(cornerRadius: 80 * scale, style: .continuous)
        .foregroundStyle(.appSurface)
    )
    .clipShape(RoundedRectangle(cornerRadius: 80 * scale, style: .continuous))
    .shadow(color: .black.opacity(0.1), radius: 2, x: 0, y: 2)
  }
}
