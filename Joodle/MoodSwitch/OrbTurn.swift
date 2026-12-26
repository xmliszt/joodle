//
//  OrbTurn.swift
//  Joodle
//

import SwiftUI

/// The turn of the mood switch, from its doodle side at 0 to its mood side at 1.
/// A new tap sends it to the other side from where it is, keeping its speed.
struct OrbTurn {
  private static let spring = Spring(response: 0.62, dampingRatio: 0.68)

  private(set) var position: Double
  private(set) var isMoving = false
  /// If `true`, the mood side was the last one the ball turned to the front.
  /// A ball that is already heading back can swing past halfway without changing this.
  private(set) var showsMoods: Bool
  private var velocity = 0.0
  private var target: Double

  init(showsMoods: Bool) {
    target = showsMoods ? 1 : 0
    position = target
    self.showsMoods = showsMoods
  }

  mutating func turnOver(reduceMotion: Bool) {
    target = 1 - target
    isMoving = true
    if reduceMotion { finish() }
  }

  mutating func advance(by interval: TimeInterval) {
    Self.spring.update(value: &position, velocity: &velocity, target: target, deltaTime: min(interval, 1.0 / 30))
    if (position > 0.5) == (target == 1) { showsMoods = target == 1 }
    if abs(position - target) < 0.002, abs(velocity) < 0.03 { finish() }
  }

  /// End the turn at once on the side it is heading for.
  mutating func finish() {
    position = target
    showsMoods = target == 1
    velocity = 0
    isMoving = false
  }
}
