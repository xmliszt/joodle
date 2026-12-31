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
  private(set) var travel: CGFloat = 84 {
    didSet { updateBand() }
  }
  private(set) var progress: CGFloat = 1
  private(set) var selected: PhotoStop = .tracing
  private(set) var settled: PhotoStop = .tracing
  private(set) var blend: SIMD3<Double>?
  private(set) var feed: CGFloat = 1 {
    didSet { updateBand() }
  }
  private(set) var saving = false
  var reduced = false {
    didSet {
      fade = nil
      blend = reduced || cold ? weights(settled) : nil
    }
  }
  var drawing = false
  private(set) var adjusting = false
  var promptOpen = false
  var hasLines = false
  /// If `true`, the canvas edits a saved doodle, so saving without lines deletes it.
  var editsDoodle = false
  var hint = PhotoHint()

  private var fade: (time: Double, from: SIMD3<Double>, to: PhotoStop)?
  private var cold = false
  private var landing: Double?
  private var closing: Double?
  private var rim: CGFloat = 0
  private var link: CADisplayLink?
  private var completion: (() -> Void)?
  private var saveTarget: PhotoStop?

  private(set) var band: CGFloat = 24
  private(set) var showAdjustments = true
  var distance: CGFloat { (24 + travel) * feed }
  var exposed: CGFloat { distance - band }
  var saveStop: PhotoStop { held ? selected : pull.stop }
  private(set) var moving = false
  private(set) var held = false
  var holdsFeatureTips: Bool { hint.light || held || moving || saving || feed != 1 }

  var entryDuration: TimeInterval { reduced ? 0.15 : 0.4 }

  private func updateBand() {
    let width = 24 * min(1, max(0, (distance - 24) / layout.pitch))
    if band == 0, !held, pull.stop == .paper { return }
    if width != band { band = width }
  }

  func install(stop: PhotoStop, layout: PhotoStripLayout, reduced: Bool, animated: Bool, ink: PhotoInk? = nil) {
    reset()
    active = true
    self.layout = layout
    pull = PhotoPull(pitch: layout.pitch, stop: stop)
    pull.outward = layout.outward
    selected = stop
    settled = stop
    showAdjustments = stop != .paper
    self.reduced = reduced
    cache.select(stop, ink: ink)
    travel = pull.position
    progress = CGFloat(stop.rawValue)
    if animated {
      landing = CACurrentMediaTime()
      feed = 0
      run()
    }
  }

  func reset() {
    let dismiss = closing == nil ? nil : completion
    active = false
    moving = false
    held = false
    drawing = false
    adjusting = false
    link?.invalidate()
    link = nil
    completion = nil
    saveTarget = nil
    fade = nil
    cold = false
    landing = nil
    closing = nil
    feed = 1
    showAdjustments = true
    blend = nil
    saving = false
    cache.prepare(nil)
    dismiss?()
  }

  func setRim(_ value: CGFloat) {
    rim = value
    if pull.hold != nil { sample(CACurrentMediaTime()) }
  }

  func adjustmentChanged(_ active: Bool) {
    guard self.active, adjusting != active else { return }
    adjusting = active
    if !active { cache.renderPending() }
    hint.pause(now: Date())
  }

  func drag(_ point: CGFloat) {
    guard !drawing, !saving, feed == 1 else { return }
    held = true
    if !hint.used { hint.pause(now: Date(), touched: true) }
    let time = CACurrentMediaTime()
    if pull.hold == nil { pull.press(point, rim: rim, time: time) }
    pull.move(point, rim: rim, time: time)
    sample(time)
  }

  func release(_ point: CGFloat) {
    guard pull.hold != nil else { return }
    held = false
    pull.release(point, rim: rim, time: CACurrentMediaTime(), reduced: reduced)
    showAdjustments = pull.stop != .paper
    moving = true
    run()
  }

  func cancel() {
    guard pull.hold != nil else { return }
    glide(to: settled)
  }

  func settleForDrawing() {
    guard moving, !held, !saving else { return }
    link?.invalidate()
    link = nil
    fade = nil
    cold = false
    pull.finish(at: .infinity)
    moving = false
    selected = pull.stop
    settled = pull.stop
    showAdjustments = settled != .paper
    cache.select(settled)
    blend = reduced ? weights(settled) : nil
    travel = pull.position
    progress = CGFloat(settled.rawValue)
  }

  func settleForBackground() {
    if held { glide(to: saveStop) }
    settleForDrawing()
  }

  func adjust(by delta: Int) {
    guard !saving, !drawing else { return }
    hint.pause(now: Date(), touched: true)
    let target = max(0, min(2, pull.stop.rawValue + delta))
    glide(to: PhotoStop.allCases[target])
  }

  func prepareSave(_ save: @escaping () -> Void) {
    saving = true
    cache.renderPending()
    let target = pull.saveStop(rim: rim, time: CACurrentMediaTime())
    saveTarget = target
    let fold = { [weak self] in
      guard let self else { return }
      if target == .tracing {
        self.glide(to: .paper, duration: 0.25, completion: save)
      } else {
        save()
      }
    }
    if moving || landing != nil || cache.preparing {
      glide(to: target, duration: 0.12, completion: fold)
    } else {
      fold()
    }
  }

  func waitForFaces() {
    cold = true
    fade = nil
    blend = weights(settled)
    run()
  }

  func cancelSave() {
    saving = false
    if let saveTarget, saveTarget != settled {
      glide(to: saveTarget)
      settleForDrawing()
    }
    saveTarget = nil
  }

  func withdraw(_ close: @escaping () -> Void) {
    closing = CACurrentMediaTime()
    completion = close
    run()
  }

  func glide(to stop: PhotoStop, duration: Double? = nil, completion: (() -> Void)? = nil) {
    held = false
    self.completion = completion
    pull.glide(to: stop, rim: rim, time: CACurrentMediaTime(), duration: reduced ? 0.15 : duration)
    showAdjustments = stop != .paper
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
    advance(to: display.targetTimestamp)
  }

  func advance(to time: TimeInterval) {
    sample(time)
    if let closing {
      let elapsed = time - closing
      feed = 1 - PhotoPull.smooth(elapsed / 0.15)
      if elapsed < (reduced ? 0.15 : 0.105) { return }
    }
    guard pull.flight == nil, fade == nil, landing == nil else { return }
    if (cold || saving) && cache.preparing { return }
    if pull.stop == .kept, cache.preparing, settled != .kept {
      moving = true
      return
    }
    link?.invalidate()
    link = nil
    guard pull.hold == nil else { return }
    closing = nil
    cold = false
    if !reduced { blend = nil }
    settled = pull.stop
    cache.select(settled)
    let done = completion
    completion = nil
    done?()
  }

  private func sample(_ time: Double) {
    if let landing {
      feed = PhotoPull.smooth((time - landing) / entryDuration)
      if feed == 1 { self.landing = nil }
    }
    pull.finish(at: time)
    travel = pull.travel(rim: rim, time: time)
    let next = pull.nearest(travel)
    if selected != next {
      for _ in 0..<abs(next.rawValue - selected.rawValue) { Haptic.playTick(major: false) }
      selected = next
    }
    if held, showAdjustments != (next != .paper) { showAdjustments = next != .paper }
    progress = pull.progress(travel: travel)
    if cold, cache.preparing {
      moving = true
      return
    }
    if cold, !reduced, pull.moving {
      cold = false
      blend = nil
    }
    if reduced || cold {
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
    moving = pull.moving || fade != nil
  }

  private func weights(_ stop: PhotoStop) -> SIMD3<Double> {
    var vector = SIMD3<Double>.zero
    vector[stop.rawValue] = 1
    return vector
  }
}
