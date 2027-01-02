import SwiftUI

@MainActor @Observable
final class PhotoStrip {
  private(set) var active = false
  var visible = true
  let cache = PhotoFaceCache()
  private(set) var layout = PhotoStripLayout()
  @ObservationIgnored private(set) var pull = PhotoPull(pitch: PhotoStripLayout.width)
  private(set) var travel: CGFloat = PhotoStripLayout.width {
    didSet { updateBand() }
  }
  private(set) var progress: CGFloat = 1
  private(set) var selected: PhotoStop = .tracing
  private(set) var settled: PhotoStop = .tracing
  private(set) var blend: SIMD3<Double>?
  private(set) var feed: CGFloat = 1 {
    didSet { updateBand() }
  }
  /// 1 while the card has slipped in to make room, without the ring following it.
  private(set) var slip: CGFloat = 0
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
  @ObservationIgnored var autoTraceLevelsOpen = false {
    didSet { makeRoomForAutoTraceLevels() }
  }

  @ObservationIgnored private var soundTime: TimeInterval?
  private var fade: (time: Double, from: SIMD3<Double>, to: PhotoStop)?
  private var cold = false
  private var landing: Double?
  private var closing: Double?
  private var slipping: (time: Double, from: CGFloat, to: CGFloat)?
  /// If `true`, the finger that pulled the strip before it moved to another edge is still down.
  private var interrupted = false
  private var rim: CGFloat = 0
  /// The rim at the finger's last move. A turning canvas moves before its new layout arrives.
  private var touchedRim: CGFloat = 0
  private var link: CADisplayLink?
  private var completion: (() -> Void)?
  private var saveTarget: PhotoStop?
  var foldedForSave: Bool { saving && saveTarget == .tracing }

  private(set) var band: CGFloat = 24
  private(set) var showAdjustments = true
  var distance: CGFloat { (24 + travel) * feed }
  var exposed: CGFloat { (distance - band) * (1 - slip) }
  private var destination: PhotoStop = .tracing
  var saveStop: PhotoStop { held ? selected : destination }
  private var touchedStop: PhotoStop { pull.saveStop(rim: touchedRim, time: CACurrentMediaTime()) }
  private(set) var moving = false
  private(set) var held = false
  var holdsFeatureTips: Bool { hint.light || held || moving || saving || feed != 1 || slip != 0 }

  var entryDuration: TimeInterval { reduced ? 0.15 : 0.4 }

  private func updateDestination() {
    destination = pull.stop
    showAdjustments = destination != .paper
  }

  private func updateBand() {
    let width = 24 * min(1, max(0, (distance - 24) / layout.pitch))
    if band == 0, !held, pull.stop == .paper { return }
    if width != band { band = width }
  }

  func install(stop: PhotoStop, layout: PhotoStripLayout, reduced: Bool, animated: Bool) {
    reset()
    active = true
    self.layout = layout
    pull = PhotoPull(pitch: layout.pitch, stop: stop)
    pull.outward = layout.outward
    selected = stop
    settled = stop
    updateDestination()
    self.reduced = reduced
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
    stopSound()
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
    slipping = nil
    slip = 0
    interrupted = false
    feed = 1
    showAdjustments = true
    blend = nil
    saving = false
    cache.prepare(nil)
    dismiss?()
  }

  /// Put the strip at the edge that has room, or hide it with `nil`. A pull ends at its nearest stop.
  func place(_ next: PhotoStripLayout?) {
    guard active else { return }
    visible = next != nil
    guard let next else {
      stopSound()
      interrupted = false
      if held { glide(to: touchedStop) }
      return
    }
    let turns = next.edge != layout.edge
    let stays = !turns && next.pitch == layout.pitch
    layout = next
    guard !stays else {
      pull.outward = next.outward
      makeRoomForAutoTraceLevels()
      return
    }
    stopSound()
    let time = CACurrentMediaTime()
    // While the canvas turns or folds the card is hidden. It comes out at the new edge afterwards.
    slip = turns ? 1 : 0
    slipping = turns ? (time + 0.35, 1, 0) : nil
    interrupted = interrupted || held
    held = false
    pull.resize(pitch: next.pitch, outward: next.outward, rim: touchedRim, time: time, reduced: reduced)
    updateDestination()
    travel = pull.travel(rim: rim, time: time)
    if pull.moving { moving = true }
    run()
  }

  /// Slip the card in while the open Auto Trace levels are in its way.
  private func makeRoomForAutoTraceLevels() {
    // A crossed ruler has slipped the card in for itself.
    guard layout.crossedRuler == nil else { return }
    let first = layout.stopAtAutoTraceLevels
    slipIn(autoTraceLevelsOpen && first.map { saveStop.rawValue >= $0.rawValue } ?? false)
  }

  /// Slip the card in, or let it out again at the same stop.
  func slipIn(_ away: Bool) {
    let target: CGFloat = away ? 1 : 0
    guard active, (slipping?.to ?? slip) != target else { return }
    stopSound()
    if held {
      glide(to: saveStop)
      interrupted = true
    }
    slipping = (CACurrentMediaTime(), slip, target)
    run()
  }

  func setRim(_ value: CGFloat) {
    rim = value
    if pull.hold != nil { sample(CACurrentMediaTime()) }
  }

  /// Report that a control for the photo is in use. `edge` is the side of a zoom ruler.
  func adjustmentChanged(_ active: Bool, at edge: HorizontalEdge? = nil) {
    if let edge, edge == layout.crossedRuler { slipIn(active) }
    guard self.active, adjusting != active else { return }
    adjusting = active
    if !active { cache.renderPending() }
    hint.pause(now: Date())
  }

  func drag(_ point: CGFloat) {
    guard !drawing, !saving, feed == 1, slip == 0, !interrupted else { return }
    held = true
    if !hint.used { hint.pause(now: Date(), touched: true) }
    let time = CACurrentMediaTime()
    touchedRim = rim
    if pull.hold == nil {
      soundTime = time
      pull.press(point, rim: rim, time: time)
    }
    pull.move(point, rim: rim, time: time)
    sample(time)
  }

  func release(_ point: CGFloat) {
    interrupted = false
    guard pull.hold != nil else { return }
    held = false
    pull.release(point, rim: rim, time: CACurrentMediaTime(), reduced: reduced)
    updateDestination()
    moving = true
    run()
  }

  func cancel() {
    interrupted = false
    guard pull.hold != nil else { return }
    stopSound()
    glide(to: touchedStop)
  }

  private func stopSound() {
    if soundTime != nil { Sound.stop(.strip) }
    soundTime = nil
  }

  func settleForDrawing() {
    guard moving, !held, !saving else { return }
    stopSound()
    link?.invalidate()
    link = nil
    fade = nil
    cold = false
    pull.finish(at: .infinity)
    moving = false
    selected = pull.stop
    settled = pull.stop
    showAdjustments = settled != .paper
    blend = reduced ? weights(settled) : nil
    travel = pull.position
    progress = CGFloat(settled.rawValue)
    if slipping != nil { run() }
  }

  func settleForBackground() {
    if held { glide(to: saveStop) }
    settleForDrawing()
  }

  func adjust(by delta: Int) {
    guard !saving, !drawing else { return }
    hint.pause(now: Date(), touched: true)
    let target = max(0, min(2, pull.stop.rawValue + delta))
    soundTime = CACurrentMediaTime()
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
        self.soundTime = CACurrentMediaTime()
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
    slipIn(false)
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
    updateDestination()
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
    guard pull.flight == nil, fade == nil, landing == nil, slipping == nil else { return }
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
    makeRoomForAutoTraceLevels()
    let done = completion
    completion = nil
    done?()
  }

  static func soundSpeed(distance: CGFloat, elapsed: TimeInterval) -> CGFloat? {
    guard elapsed >= 0.004 else { return nil }
    return abs(distance) / elapsed
  }

  private func sample(_ time: Double) {
    if let landing {
      feed = PhotoPull.smooth((time - landing) / entryDuration)
      if feed == 1 { self.landing = nil }
    }
    if let slipping {
      let t = min(1, max(0, (time - slipping.time) / 0.17))
      slip = slipping.from + (slipping.to - slipping.from) * (1 - pow(1 - t, 3))
      if t == 1 { self.slipping = nil }
    }
    pull.finish(at: time)
    let previous = travel
    travel = pull.travel(rim: rim, time: time)
    if let soundTime, time > soundTime, visible {
      if let speed = Self.soundSpeed(distance: travel - previous, elapsed: time - soundTime) {
        Sound.move(.strip, speed: speed)
      }
      self.soundTime = time
    }
    let next = pull.nearest(travel)
    if selected != next {
      if soundTime != nil && visible { Sound.play(.flap) }
      for _ in 0..<abs(next.rawValue - selected.rawValue) { Haptic.playTick(major: false) }
      selected = next
    }
    if !held && pull.flight == nil { stopSound() }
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
