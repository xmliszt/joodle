import Foundation
import QuartzCore

/// Times the film's updates and the main thread's work between them.
///
/// It runs no display link of its own, because one would raise the display's
/// refresh rate and hide a slow drag. A drag is timed by its touches, which
/// arrive once per refresh, and a coasting strip by its own display link.
@MainActor
@Observable
final class FilmMeter {
  enum Phase: CaseIterable { case drag, coast }

  struct Summary {
    let intervals: [Double]
    let work: [Double]

    var refreshRate: Double { 1000 / max(at(0.5, of: intervals), 0.1) }

    func at(_ rank: Double, of values: [Double]) -> Double {
      values.isEmpty ? 0 : values[min(values.count - 1, Int(Double(values.count) * rank))]
    }
  }

  private(set) var summaries: [Phase: Summary] = [:]
  @ObservationIgnored private var samples: [Phase: [(interval: Double, work: Double)]] = [:]
  @ObservationIgnored private var updated: CFTimeInterval?
  @ObservationIgnored private var shown: CFTimeInterval = 0
  @ObservationIgnored private var woke = CACurrentMediaTime()
  @ObservationIgnored private var busy = 0.0
  @ObservationIgnored private var observers: [CFRunLoopObserver] = []

  init() {
    observe(.afterWaiting, order: .min) { $0.woke = CACurrentMediaTime() }
    observe(.beforeWaiting, order: .max) { $0.busy += CACurrentMediaTime() - $0.woke }
  }

  isolated deinit {
    for observer in observers { CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes) }
  }

  /// Forget the last update, so the pause before a new movement isn't timed.
  func start() { updated = nil }

  func record(_ phase: Phase) {
    let now = CACurrentMediaTime()
    let work = busy + now - woke
    defer {
      updated = now
      busy = 0
      woke = now
    }
    guard let updated else { return }
    let interval = now - updated
    // A long gap with an idle main thread is a resting finger, not a late frame.
    if phase == .drag, interval > 0.04, work < interval / 2 { return }
    samples[phase, default: []].append((interval * 1000, work * 1000))
    if samples[phase]!.count > 360 { samples[phase]!.removeFirst(120) }
    if now - shown > 0.5 { show() }
  }

  func show() {
    shown = CACurrentMediaTime()
    summaries = samples.mapValues { Summary(intervals: $0.map(\.interval).sorted(), work: $0.map(\.work).sorted()) }
  }

  private func observe(_ activity: CFRunLoopActivity, order: CFIndex, action: @escaping (FilmMeter) -> Void) {
    let observer = CFRunLoopObserverCreateWithHandler(nil, activity.rawValue, true, order) { [weak self] _, _ in
      MainActor.assumeIsolated {
        if let self { action(self) }
      }
    }
    guard let observer else { return }
    observers.append(observer)
    CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
  }
}
