//
//  OrbMotion.swift
//  Joodle
//

import SwiftUI

/// Turns the mood switch on the display's refresh.
@MainActor
@Observable
final class OrbMotion {
  private(set) var turn: OrbTurn
  /// Runs when the calendar should show the other view, see `OrbTurn.showsMoods`.
  @ObservationIgnored var onChange: ((Bool) -> Void)?
  /// Runs when a turn comes to rest.
  @ObservationIgnored var onSettle: (() -> Void)?
  @ObservationIgnored private var link: CADisplayLink?
  @ObservationIgnored private var previous: CFTimeInterval = 0

  init(showsMoods: Bool) {
    turn = OrbTurn(showsMoods: showsMoods)
  }

  func turnOver(reduceMotion: Bool) {
    update { $0.turnOver(reduceMotion: reduceMotion) }
    if turn.isMoving { run() } else { onSettle?() }
  }

  /// End the turn at once, for when the switch leaves the screen.
  func finish() {
    update { $0.finish() }
  }

  /// Show the side for a view that was changed somewhere else.
  func show(_ showsMoods: Bool) {
    guard showsMoods != turn.showsMoods else { return }
    update { $0 = OrbTurn(showsMoods: showsMoods) }
  }

  func advance(by interval: TimeInterval) {
    guard turn.isMoving else { return }
    update { $0.advance(by: interval) }
    if !turn.isMoving { onSettle?() }
  }

  private func run() {
    guard link == nil else { return }
    previous = CACurrentMediaTime()
    let link = CADisplayLink(target: FilmTick { [weak self] link in
      guard let self else { return link.invalidate() }
      let interval = link.targetTimestamp - previous
      previous = link.targetTimestamp
      advance(by: interval)
    }, selector: #selector(FilmTick.fire))
    link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
    link.add(to: .main, forMode: .common)
    self.link = link
  }

  private func update(_ change: (inout OrbTurn) -> Void) {
    let showedMoods = turn.showsMoods
    change(&turn)
    if turn.showsMoods != showedMoods { onChange?(turn.showsMoods) }
    guard !turn.isMoving else { return }
    link?.invalidate()
    link = nil
  }
}
