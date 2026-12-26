//
//  MoodViewButton.swift
//  Joodle
//

import SwiftUI

/// Switches the calendar between doodle view and mood view. The switch is a
/// glass ball that turns over to show the view it changed to.
struct MoodViewButton: View {
  @Environment(\.userPreferences) private var userPreferences
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
  @Environment(\.colorScheme) private var colorScheme
  @Environment(\.colorSchemeContrast) private var contrast
  @Environment(\.displayScale) private var displayScale
  @State private var motion = OrbMotion(showsMoods: UserPreferences.shared.showsMoodView)

  /// If `true`, the button is a label with a picture, the only kind the Duo's sensor bar shows.
  var inSensorBar = false

  private var stateLabel: LocalizedStringKey { userPreferences.showsMoodView ? "Mood view, on" : "Mood view, off" }

  var body: some View {
    button
      .accessibilityLabel(stateLabel)
      .onAppear {
        motion.onChange = { userPreferences.showsMoodView = $0 }
        motion.onSettle = { Haptic.play() }
      }
      .onDisappear { motion.finish() }
      .onChange(of: userPreferences.showsMoodView) { motion.show(userPreferences.showsMoodView) }
  }

  @ViewBuilder
  private var button: some View {
    if inSensorBar {
      Button(action: turnOver) {
        Label {
          Text(stateLabel)
        } icon: {
          if let picture = orb(at: motion.turn.position).picture(scale: displayScale) {
            Image(uiImage: picture)
          }
        }
      }
    } else {
      Button(action: turnOver) { face }
        .buttonStyle(OrbButtonStyle())
    }
  }

  @ViewBuilder
  private var face: some View {
    if reduceMotion {
      ZStack {
        orb(at: 0).opacity(motion.turn.showsMoods ? 0 : 1)
        orb(at: 1).opacity(motion.turn.showsMoods ? 1 : 0)
      }
      .animation(.easeInOut(duration: 0.25), value: motion.turn.showsMoods)
    } else {
      orb(at: motion.turn.position)
    }
  }

  private func turnOver() {
    motion.turnOver(reduceMotion: reduceMotion)
  }

  private func orb(at position: Double) -> MoodOrb {
    MoodOrb(
      position: position,
      look: .init(dark: colorScheme == .dark, moreContrast: contrast == .increased, opaque: reduceTransparency))
  }
}

private struct OrbButtonStyle: ButtonStyle {
  func makeBody(configuration: Configuration) -> some View {
    glass(configuration.label)
      .scaleEffect(configuration.isPressed ? 0.9 : 1)
      .animation(.spring(response: 0.25, dampingFraction: 0.6), value: configuration.isPressed)
      .contentShape(Circle())
  }

  @ViewBuilder
  private func glass(_ orb: some View) -> some View {
    if #available(iOS 26, *) {
      orb.glassEffect(.regular, in: Circle())
    } else {
      orb.background(.appSurface, in: Circle())
    }
  }
}
