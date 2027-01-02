import SwiftUI
import UIKit

/// Drives the strip on the display's refresh and clicks once per frame.
@MainActor
@Observable
final class FilmReel {
  private(set) var travel: FilmTravel {
    didSet { if travel.frame != frame { frame = travel.frame } }
  }
  /// The frame nearest the gate. Changes once per frame, not on every refresh.
  private(set) var frame: Int
  /// Saves the mood of a stop, and returns `false` if the day keeps the one it had.
  @ObservationIgnored var onSave: ((Mood?) -> Bool)?
  @ObservationIgnored private var saved: Mood?
  @ObservationIgnored private var link: CADisplayLink?
  @ObservationIgnored private var previous: CFTimeInterval = 0
  @ObservationIgnored private var impact: UIImpactFeedbackGenerator?

  init(mood: Mood?) {
    saved = mood
    let frame = Mood.frame(of: mood)
    self.frame = frame
    travel = FilmTravel(frame: frame, last: Mood.frames.count - 1)
  }

  var mood: Mood? { Mood.frames[frame] }

  func hold(after frames: Double = 0) {
    stop()
    impact = impact ?? UIImpactFeedbackGenerator(style: .rigid)
    impact?.prepare()
    travel.hold(after: frames)
  }

  func pull(by frames: Double) {
    if travel.pull(by: frames) { click() }
  }

  func release(velocity: Double, reduceMotion: Bool) {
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
    if travel.finish() { impactClick() }
    save()
  }

  /// Save a new mood once, or wind back to the one the day keeps.
  private func save() {
    guard let onSave, mood != saved else { return }
    if onSave(mood) {
      saved = mood
    } else {
      if travel.wind(to: Mood.frame(of: saved), reduceMotion: true) { impactClick() }
    }
  }

  private func run() {
    guard travel.moving else {
      stop()
      if travel.seated { save() }
      return
    }
    guard link == nil else { return }
    previous = CACurrentMediaTime()
    let link = CADisplayLink(target: FilmTick { [weak self] link in
      guard let self else { return link.invalidate() }
      tick(link)
    }, selector: #selector(FilmTick.fire))
    link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
    link.add(to: .main, forMode: .common)
    self.link = link
  }

  private func tick(_ link: CADisplayLink) {
    let clicks = travel.advance(by: link.targetTimestamp - previous)
    previous = link.targetTimestamp
    if clicks > 0 { click() }
    if !travel.moving { run() }
  }

  private func stop() {
    link?.invalidate()
    link = nil
  }

  private func click() {
    Sound.tick(.frame)
    impactClick()
  }

  private func impactClick() {
    guard UserPreferences.shared.enableHaptic else { return }
    let impact = impact ?? UIImpactFeedbackGenerator(style: .rigid)
    self.impact = impact
    impact.impactOccurred()
    impact.prepare()
  }
}

/// A display link keeps its target alive, so it holds this instead of the object that moves.
final class FilmTick: NSObject {
  private let action: (CADisplayLink) -> Void

  init(action: @escaping (CADisplayLink) -> Void) { self.action = action }

  @objc func fire(_ link: CADisplayLink) { action(link) }
}
