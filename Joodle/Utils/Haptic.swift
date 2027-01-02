//
//  Haptic.swift
//  Joodle
//
//  Created by Li Yuxuan on 14/8/25.
//

import UIKit

struct Haptic {

  /**
   Play a haptic with given intensity

   - Parameters: with intensity: feedback intensity, default light
   */
  static func play(with intensity: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
    let isHapticEnabled = UserPreferences.shared.enableHaptic;
    guard isHapticEnabled else { return }

    let impactFeedback = UIImpactFeedbackGenerator(style: intensity)
    impactFeedback.impactOccurred()
  }

  /// Play a stronger tap for a major tick.
  static func playTick(major: Bool) {
    guard UserPreferences.shared.enableHaptic else { return }

    UIImpactFeedbackGenerator(style: major ? .medium : .light).impactOccurred()
  }
}
