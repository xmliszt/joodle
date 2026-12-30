//
//  ShareCardMoodCell.swift
//  Joodle
//

import SwiftUI

/// One day of a Day, Week or Month share card that shows moods. A day with neither a mood nor a doodle to show stays empty.
struct ShareCardMoodCell: View {
  let moods: WidgetMoods
  let date: Date
  let entry: DayEntry?
  let highResDrawing: UIImage?
  let size: CGFloat
  let scale: CGFloat
  var border = ShareCardMoodBorder.cell

  private var mark: WidgetMoods.Mark? {
    moods.mark(on: CalendarDate.from(date).dateString, hasDrawing: entry?.drawingData?.isEmpty == false, fullColor: true)
  }

  var body: some View {
    if let mark {
      MoodDayView(
        mark: mark, date: date, faceSide: size * scale * 0.8, dotSide: size * scale * 0.15, showEmptyDots: false
      ) { color in
        DrawingPreviewView(entry: entry, highResDrawing: highResDrawing, size: size, scale: scale, tint: color, moodBorder: border)
      }
      .accessibilityHidden(true)
    }
  }
}
