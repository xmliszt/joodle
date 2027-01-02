//
//  MoodViewButton.swift
//  Joodle
//

import SwiftUI

/// Switches the calendar between doodle view and mood view. The switch is a
/// glass button whose icon turns over like a ball to show the view it changed to.
struct MoodViewButton: View {
  @Environment(\.userPreferences) private var userPreferences
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.displayScale) private var displayScale
  @State private var motion = OrbMotion(showsMoods: UserPreferences.shared.showsMoodView)

  /// If `true`, the button is a label with a picture, the only kind the Duo's sensor bar shows.
  var inSensorBar = false

  private var stateLabel: LocalizedStringKey { userPreferences.showsMoodView ? "Mood view, on" : "Mood view, off" }

  var body: some View {
    button
      .interactionSounds(visible: motion.turn.isMoving)
      .accessibilityLabel(stateLabel)
      .onAppear {
        motion.onChange = { userPreferences.showsMoodView = $0 }
        motion.onSettle = {
          Sound.brief(.latch)
          Haptic.play()
        }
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
          if let picture = MoodOrb.picture(at: motion.turn.position, scale: displayScale) {
            Image(uiImage: picture)
          }
        }
      }
    } else {
      Button(action: turnOver) { face }
        .circularGlassButton()
    }
  }

  @ViewBuilder
  private var face: some View {
    if reduceMotion {
      ZStack {
        MoodOrb(position: 0).opacity(motion.turn.showsMoods ? 0 : 1)
        MoodOrb(position: 1).opacity(motion.turn.showsMoods ? 1 : 0)
      }
      .animation(.easeInOut(duration: 0.25), value: motion.turn.showsMoods)
    } else {
      MoodOrb(position: motion.turn.position)
    }
  }

  private func turnOver() {
    FeatureTipManager.shared.markSeen(FeatureTipDefinitions.TipID.moodView)
    motion.turnOver(reduceMotion: reduceMotion)
  }
}
