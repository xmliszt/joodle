import SwiftUI

struct PhotoStripLayout: Equatable {
  var edge: Edge = .bottom
  var pitch: CGFloat = 84
  var sketchSide: CGFloat = 54
  var printSide: CGFloat = 100
  var outward: CGFloat = 12

  func coordinate(_ point: CGPoint) -> CGFloat {
    switch edge {
    case .bottom: point.y
    case .top: -point.y
    case .trailing: point.x
    case .leading: -point.x
    }
  }

  var angle: Angle {
    switch edge {
    case .bottom: .zero
    case .top: .degrees(180)
    case .trailing: .degrees(-90)
    case .leading: .degrees(90)
    }
  }
}

@MainActor @Observable
final class PhotoStrip {
  private(set) var active = false
  var visible = true
  let cache = PhotoFaceCache()
  private(set) var layout = PhotoStripLayout()
  @ObservationIgnored private(set) var pull = PhotoPull(pitch: 84)
  private(set) var travel: CGFloat = 84
  private(set) var progress: CGFloat = 1
  private(set) var selected: PhotoStop = .tracing
  private(set) var settled: PhotoStop = .tracing
  private(set) var blend: SIMD3<Double>?
  private(set) var feed: CGFloat = 1
  private(set) var saving = false
  var reduced = false
  var drawing = false
  var promptOpen = false
  var hasLines = false
  var hint = PhotoHint()

  private var fade: (time: Double, from: SIMD3<Double>, to: PhotoStop)?
  private var landing: Double?
  private var closing: Double?
  private var rim: CGFloat = 0
  private var link: CADisplayLink?
  private var completion: (() -> Void)?

  var band: CGFloat { 24 * min(1, max(0, (distance - 24) / layout.pitch)) }
  var distance: CGFloat { (24 + travel) * feed }
  var exposed: CGFloat { distance - band }
  var showAdjustments: Bool { !active || selected != .paper }
  private(set) var moving = false

  func install(stop: PhotoStop, layout: PhotoStripLayout, reduced: Bool, animated: Bool) {
    reset()
    active = true
    self.layout = layout
    self.reduced = reduced
    pull = PhotoPull(pitch: layout.pitch, stop: stop)
    pull.outward = layout.outward
    selected = stop
    settled = stop
    travel = pull.position
    progress = CGFloat(stop.rawValue)
    if animated {
      landing = CACurrentMediaTime()
      feed = 0
      run()
    }
  }

  func reset() {
    active = false
    moving = false
    drawing = false
    link?.invalidate()
    link = nil
    completion = nil
    fade = nil
    landing = nil
    closing = nil
    feed = 1
    blend = nil
    saving = false
    cache.prepare(nil)
  }

  func setRim(_ value: CGFloat) {
    rim = value
    if pull.hold != nil { sample(CACurrentMediaTime()) }
  }

  func drag(_ point: CGFloat) {
    guard !drawing, !saving, feed == 1 else { return }
    if !hint.used { hint.pause(now: Date(), touched: true) }
    let time = CACurrentMediaTime()
    if pull.hold == nil { pull.press(point, rim: rim, time: time) }
    pull.move(point, rim: rim, time: time)
    sample(time)
  }

  func release(_ point: CGFloat) {
    guard pull.hold != nil else { return }
    pull.release(point, rim: rim, time: CACurrentMediaTime(), reduced: reduced)
    moving = true
    run()
  }

  func cancel() {
    guard pull.hold != nil else { return }
    glide(to: settled)
  }

  func adjust(by delta: Int) {
    guard !saving, !drawing else { return }
    hint.pause(now: Date(), touched: true)
    let target = max(0, min(2, pull.stop.rawValue + delta))
    glide(to: PhotoStop.allCases[target])
  }

  func prepareSave(_ save: @escaping () -> Void) {
    saving = true
    let target = pull.saveStop(rim: rim, time: CACurrentMediaTime())
    let fold = { [weak self] in
      guard let self else { return }
      if target == .tracing {
        self.glide(to: .paper, duration: 0.25, completion: save)
      } else {
        save()
      }
    }
    if moving || landing != nil {
      glide(to: target, duration: 0.12, completion: fold)
    } else {
      fold()
    }
  }

  func cancelSave() {
    saving = false
  }

  func withdraw(_ close: @escaping () -> Void) {
    closing = CACurrentMediaTime()
    completion = close
    run()
  }

  func glide(to stop: PhotoStop, duration: Double? = nil, completion: (() -> Void)? = nil) {
    self.completion = completion
    pull.glide(to: stop, rim: rim, time: CACurrentMediaTime(), duration: reduced ? 0.15 : duration)
    moving = true
    run()
  }

  private func run() {
    guard link == nil else { return }
    let display = CADisplayLink(target: self, selector: #selector(tick))
    display.add(to: .main, forMode: .common)
    link = display
  }

  @objc private func tick(_ display: CADisplayLink) {
    sample(display.targetTimestamp)
    if let closing {
      let elapsed = display.targetTimestamp - closing
      feed = 1 - PhotoPull.smooth(elapsed / 0.15)
      if elapsed < (reduced ? 0.15 : 0.105) { return }
      self.closing = nil
    }
    guard pull.flight == nil, fade == nil, landing == nil else { return }
    link?.invalidate()
    link = nil
    guard pull.hold == nil else { return }
    settled = pull.stop
    let done = completion
    completion = nil
    done?()
  }

  private func sample(_ time: Double) {
    if let landing {
      feed = PhotoPull.smooth((time - landing) / (reduced ? 0.15 : 0.4))
      if feed == 1 { self.landing = nil }
    }
    pull.finish(at: time)
    travel = pull.travel(rim: rim, time: time)
    let next = pull.nearest(travel)
    if selected != next {
      for _ in 0..<abs(next.rawValue - selected.rawValue) { Haptic.playTick(major: false) }
      selected = next
    }
    if reduced {
      let target = pull.hold == nil ? pull.stop : next
      if (fade?.to ?? settled) != target {
        fade = (time, blend ?? weights(settled), target)
        run()
      }
      if let fade {
        let t = PhotoPull.smooth((time - fade.time) / 0.15)
        blend = fade.from * (1 - t) + weights(fade.to) * t
        if t == 1 {
          self.fade = nil
          settled = fade.to
        }
      }
    }
    progress = pull.progress(travel: travel)
    moving = pull.moving || fade != nil
  }

  private func weights(_ stop: PhotoStop) -> SIMD3<Double> {
    var vector = SIMD3<Double>.zero
    vector[stop.rawValue] = 1
    return vector
  }
}
