//
//  OrbTurn.swift
//  Joodle
//

import SwiftUI

/// The turn of the mood switch, counted in half turns. Its doodle side is in
/// front at 0 and its mood side at 1. A tap adds a half turn in the same
/// direction, keeping the ball's speed.
struct OrbTurn {
  /// Does not swing past its side, which would look like turning back.
  private static let spring = Spring(response: 0.55, dampingRatio: 1)

  private(set) var position: Double
  private(set) var isMoving = false
  /// If `true`, the calendar shows moods. This changes three quarters into the last
  /// half turn, when the new icon is clearly in front. That leaves time for the second
  /// tap of a double tap, and a side the ball only passes on its way changes nothing.
  private(set) var showsMoods: Bool
  private var velocity = 0.0
  private var target: Double

  init(showsMoods: Bool) {
    target = showsMoods ? 1 : 0
    position = target
    self.showsMoods = showsMoods
  }

  private var endsOnMoods: Bool { !target.truncatingRemainder(dividingBy: 2).isZero }

  mutating func turnOver(reduceMotion: Bool) {
    target += 1
    isMoving = true
    if reduceMotion { finish() }
  }

  mutating func advance(by interval: TimeInterval) {
    Self.spring.update(value: &position, velocity: &velocity, target: target, deltaTime: min(interval, 1.0 / 30))
    if position > target - 0.25 { showsMoods = endsOnMoods }
    if target - position < 0.002 { finish() }
  }

  /// End the turn at once on the side it is heading for.
  mutating func finish() {
    self = OrbTurn(showsMoods: endsOnMoods)
  }
}
