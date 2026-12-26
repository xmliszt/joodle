//
//  MoodFaceView.swift
//  Joodle
//

import SwiftUI

/// A mood's face, drawn by the doodle renderer. It wiggles for everyone, also
/// without Joodle Pro, and stays still with Reduce Motion.
struct MoodFaceView: View {
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.allowsWiggleAnimation) private var allowsWiggleAnimation

  let mood: Mood
  let side: CGFloat

  var body: some View {
    DrawingDisplayView(
      entry: nil,
      doodle: MoodFace.drawingData(for: mood).map { Doodle(drawingData: $0) },
      displaySize: side,
      strokeMultiplier: MoodFace.strokeMultiplier(side: side),
      skipAppearAnimation: true,
      tint: mood.color
    )
    .environment(\.forcesWiggleAnimation, true)
    .environment(\.allowsWiggleAnimation, allowsWiggleAnimation && !reduceMotion)
    .accessibilityHidden(true)
  }
}
