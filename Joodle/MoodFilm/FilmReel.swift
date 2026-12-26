import SwiftUI
import UIKit

/// Drives the strip on the display's refresh and clicks once per frame.
@MainActor
@Observable
final class FilmReel {
  private(set) var travel: FilmTravel
  static var meter: FilmMeter?
  @ObservationIgnored var onSettle: ((Int) -> Void)?
  @ObservationIgnored private var link: CADisplayLink?
  @ObservationIgnored private var previous: CFTimeInterval = 0
  @ObservationIgnored private var impact: UIImpactFeedbackGenerator?

  init(mood: FilmMood?) {
    travel = FilmTravel(frame: FilmMood.frame(of: mood), last: FilmMood.frames.count - 1)
  }

  var mood: FilmMood? { FilmMood.frames[travel.frame] }

  func hold() {
    stop()
    impact = impact ?? UIImpactFeedbackGenerator(style: .rigid)
    impact?.prepare()
    travel.hold()
    Self.meter?.start()
  }

  func pull(by frames: Double) {
    Self.meter?.record(.drag)
    if travel.pull(by: frames) { click() }
  }

  func release(velocity: Double, reduceMotion: Bool) {
    guard travel.held else { return }
    if travel.release(velocity: velocity, reduceMotion: reduceMotion) { click() }
    run()
  }

  func wind(to frame: Int, reduceMotion: Bool) {
    if travel.wind(to: frame, reduceMotion: reduceMotion) { click() }
    run()
  }

  /// Seat the strip at once, for example when the sheet closes mid-travel.
  func finish() {
    guard !travel.seated else { return }
    stop()
    if travel.finish() { click() }
    onSettle?(travel.frame)
  }

  private func run() {
    guard travel.moving else {
      stop()
      if travel.seated { onSettle?(travel.frame) }
      return
    }
    guard link == nil else { return }
    previous = CACurrentMediaTime()
    Self.meter?.start()
    let link = CADisplayLink(target: FilmTick { [weak self] in self?.tick($0) }, selector: #selector(FilmTick.fire))
    link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
    link.add(to: .main, forMode: .common)
    self.link = link
  }

  private func tick(_ link: CADisplayLink) {
    Self.meter?.record(.coast)
    let clicks = travel.advance(by: link.targetTimestamp - previous)
    previous = link.targetTimestamp
    if clicks > 0 { click() }
    if !travel.moving { run() }
  }

  private func stop() {
    Self.meter?.show()
    link?.invalidate()
    link = nil
  }

  private func click() {
    guard UserPreferences.shared.enableHaptic else { return }
    let impact = impact ?? UIImpactFeedbackGenerator(style: .rigid)
    self.impact = impact
    impact.impactOccurred()
    impact.prepare()
  }
}

/// A display link keeps its target alive, so it holds this instead of the reel.
final class FilmTick: NSObject {
  private let action: (CADisplayLink) -> Void

  init(action: @escaping (CADisplayLink) -> Void) { self.action = action }

  @objc func fire(_ link: CADisplayLink) { action(link) }
}
