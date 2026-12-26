//
//  MushroomIcon.swift
//  Joodle
//

import SwiftUI

/// Joodle's mushroom, drawn in an even stroke that stays clear at icon size.
struct MushroomIcon: View {
  /// Each stroke starts at a point, then adds curves as control and end points, on a 24 by 24 canvas.
  private static let strokes: [[CGPoint]] = [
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
    // Spots
    [CGPoint(x: 6.9, y: 10.6), CGPoint(x: 7.0, y: 10.5), CGPoint(x: 7.1, y: 10.6)],
    [CGPoint(x: 11.0, y: 7.2), CGPoint(x: 11.2, y: 7.1), CGPoint(x: 11.4, y: 7.2)],
    [CGPoint(x: 15.6, y: 10.0), CGPoint(x: 15.9, y: 9.9), CGPoint(x: 16.2, y: 10.1)],
  ]

  private static let path = Path { path in
    for stroke in strokes {
      path.move(to: stroke[0])
      for index in stride(from: 1, to: stroke.count, by: 2) {
        path.addQuadCurve(to: stroke[index + 1], control: stroke[index])
      }
    }
  }

  let side: CGFloat

  var body: some View {
    Self.path
      .applying(CGAffineTransform(scaleX: side / 24, y: side / 24))
      .stroke(style: StrokeStyle(lineWidth: 2.1 * side / 24, lineCap: .round, lineJoin: .round))
      .frame(width: side, height: side)
  }
}
