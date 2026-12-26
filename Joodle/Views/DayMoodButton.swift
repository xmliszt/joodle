//
//  DayMoodButton.swift
//  Joodle
//

import SwiftUI

/// Shows a day's mood in its header, and opens the sheet that changes it.
struct DayMoodButton: View {
  private static let headerFaceSide: CGFloat = 26
  private static let barFaceSide: CGFloat = 24

  @Environment(\.colorScheme) private var colorScheme

  let mood: Mood?
  /// If `true`, the button is a label with a picture, the only kind the Duo's sensor bar shows.
  let inSensorBar: Bool
  let action: () -> Void

  var body: some View {
    button
      .tint(.primary)
      .accessibilityLabel("Mood")
      .accessibilityValue(Text(Mood.title(of: mood)))
  }

  @ViewBuilder
  private var button: some View {
    if inSensorBar {
      Button(action: action) {
        Label { Text("Mood") } icon: { barIcon }
      }
    } else {
      Button(action: action) { headerIcon }
        .circularGlassButton()
    }
  }

  @ViewBuilder
  private var headerIcon: some View {
    if let mood {
      MoodFaceView(mood: mood, side: Self.headerFaceSide)
        .frame(width: 44, height: 44)
        .contentShape(Rectangle())
    } else {
      emptyFace
    }
  }

  private var barIcon: Image {
    guard let mood else { return emptyFace }
    return Image(uiImage: MoodFace.picture(of: mood, side: Self.barFaceSide, colorScheme: colorScheme))
  }

  private var emptyFace: Image { Image(systemName: "face.dashed") }
}
