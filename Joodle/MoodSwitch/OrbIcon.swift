//
//  OrbIcon.swift
//  Joodle
//

import SwiftUI

/// An icon on the ball, on a 24 by 24 canvas.
struct OrbIcon: View {
  struct Drawing {
    let lines: Path
    /// The mushroom's spots and the smiley's eyes, drawn a little heavier than the lines.
    let dots: Path
  }

  /// Joodle's mushroom.
  static let mushroom = Drawing(
    lines: path([
      // Cap
      [
        CGPoint(x: 2.4, y: 12.6), CGPoint(x: 2.6, y: 3.0), CGPoint(x: 12, y: 2.8), CGPoint(x: 21.4, y: 3.0),
        CGPoint(x: 21.6, y: 12.4), CGPoint(x: 21.2, y: 14.2), CGPoint(x: 17, y: 14.4), CGPoint(x: 12, y: 14.9),
        CGPoint(x: 7, y: 14.6), CGPoint(x: 2.9, y: 14.4), CGPoint(x: 2.4, y: 12.6),
      ],
      // Stem
      [
        CGPoint(x: 8.8, y: 14.8), CGPoint(x: 9.4, y: 17.4), CGPoint(x: 8.4, y: 19.6), CGPoint(x: 8.2, y: 21.9),
        CGPoint(x: 12, y: 21.8), CGPoint(x: 15.9, y: 21.9), CGPoint(x: 15.6, y: 19.6), CGPoint(x: 14.7, y: 17.4),
        CGPoint(x: 15.2, y: 14.7),
      ],
    ]),
    dots: path([
      [CGPoint(x: 6.9, y: 10.6), CGPoint(x: 7.0, y: 10.5), CGPoint(x: 7.1, y: 10.6)],
      [CGPoint(x: 11.0, y: 7.2), CGPoint(x: 11.2, y: 7.1), CGPoint(x: 11.4, y: 7.2)],
      [CGPoint(x: 15.6, y: 10.0), CGPoint(x: 15.9, y: 9.9), CGPoint(x: 16.2, y: 10.1)],
    ]))

  static let smiley = Drawing(
    lines: path([
      // Head
      [
        CGPoint(x: 21.5, y: 12), CGPoint(x: 21.5, y: 15.9), CGPoint(x: 18.7, y: 18.7), CGPoint(x: 15.9, y: 21.5),
        CGPoint(x: 12, y: 21.5), CGPoint(x: 8.1, y: 21.5), CGPoint(x: 5.3, y: 18.7), CGPoint(x: 2.5, y: 15.9),
        CGPoint(x: 2.5, y: 12), CGPoint(x: 2.5, y: 8.1), CGPoint(x: 5.3, y: 5.3), CGPoint(x: 8.1, y: 2.5),
        CGPoint(x: 12, y: 2.5), CGPoint(x: 15.9, y: 2.5), CGPoint(x: 18.7, y: 5.3), CGPoint(x: 21.5, y: 8.1),
        CGPoint(x: 21.5, y: 12),
      ],
      // Smile
      [CGPoint(x: 7.8, y: 14.4), CGPoint(x: 12, y: 18.8), CGPoint(x: 16.2, y: 14.4)],
    ]),
    dots: path([
      [CGPoint(x: 8.9, y: 9.4), CGPoint(x: 8.9, y: 9.8), CGPoint(x: 8.9, y: 10.2)],
      [CGPoint(x: 15.1, y: 9.4), CGPoint(x: 15.1, y: 9.8), CGPoint(x: 15.1, y: 10.2)],
    ]))

  /// Return a path where each stroke starts at a point, then adds curves as control and end points.
  private static func path(_ strokes: [[CGPoint]]) -> Path {
    Path { path in
      for stroke in strokes {
        path.move(to: stroke[0])
        for index in stride(from: 1, to: stroke.count, by: 2) {
          path.addQuadCurve(to: stroke[index + 1], control: stroke[index])
        }
      }
    }
  }

  let icon: Drawing
  let lineWidth: CGFloat

  var body: some View {
    ZStack {
      icon.lines.stroke(style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round))
      icon.dots.stroke(style: StrokeStyle(lineWidth: 2.1, lineCap: .round, lineJoin: .round))
    }
    .frame(width: 24, height: 24)
  }
}
