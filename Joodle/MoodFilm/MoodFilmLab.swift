#if DEBUG
import SwiftUI

extension EnvironmentValues {
  /// Replaces the motion sensor's light, which simulators lack.
  @Entry var simulatedTilt: CGPoint?
}

extension Notification.Name {
  static let openMoodFilmFromDebug = Notification.Name("openMoodFilmFromDebug")
}

/// Shows the picker over the real day panel for
/// `joodle://debug/mood-film?mood=good&empty=1&tilt=sway&meter=1`. Nothing is saved.
private struct MoodFilmLab: ViewModifier {
  let date: Date?
  let doodle: Doodle?
  let sideBySide: Bool

  @Environment(\.layoutContext) private var layoutContext
  @State private var presented = false
  @State private var mood: FilmMood?
  @State private var empty = false
  @State private var sway = false
  @State private var tilt: CGPoint?
  @State private var meter: FilmFrameMeter?

  func body(content: Content) -> some View {
    content
      .moodFilmSheet(isPresented: $presented, date: date ?? .now, doodle: empty ? nil : doodle, mood: mood) { mood = $0 }
      .environment(\.simulatedTilt, tilt)
      .onReceive(NotificationCenter.default.publisher(for: .openMoodFilmFromDebug)) { notification in
        guard (layoutContext.layoutClass == .wide) == sideBySide, let url = notification.object as? URL else { return }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        mood = value("mood").flatMap(FilmMood.init)
        empty = value("empty") == "1"
        sway = value("tilt") == "sway"
        meter = value("meter") == "1" ? FilmFrameMeter() : nil
        presented = true
      }
      .overlay(alignment: .top) {
        if presented, let meter {
          Text(verbatim: meter.report)
            .font(.system(size: 13, weight: .medium, design: .monospaced))
            .padding(8)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
            .allowsHitTesting(false)
        }
      }
      .task(id: sway && presented) {
        guard sway, presented else {
          tilt = nil
          return
        }
        let start = CACurrentMediaTime()
        while !Task.isCancelled {
          let time = CACurrentMediaTime() - start
          tilt = CGPoint(x: 0.5 * sin(time * 1.1), y: 0.22 * sin(time * 0.7))
          try? await Task.sleep(for: .milliseconds(16))
        }
      }
  }
}

/// Main-thread work per frame and the display's frame interval, over the last 240 frames.
@MainActor
@Observable
private final class FilmFrameMeter {
  private(set) var report = "…"
  @ObservationIgnored private var work: [Double] = []
  @ObservationIgnored private var intervals: [Double] = []
  @ObservationIgnored private var woke = CACurrentMediaTime()
  @ObservationIgnored private var busy = 0.0
  @ObservationIgnored private var shown = 0.0
  @ObservationIgnored private var observer: CFRunLoopObserver?
  @ObservationIgnored private var link: CADisplayLink?

  init() {
    let activities = CFRunLoopActivity.afterWaiting.rawValue | CFRunLoopActivity.beforeWaiting.rawValue
    observer = CFRunLoopObserverCreateWithHandler(nil, activities, true, .max) { [weak self] _, activity in
      MainActor.assumeIsolated {
        guard let self else { return }
        let now = CACurrentMediaTime()
        if activity == .afterWaiting { self.woke = now } else { self.busy += now - self.woke }
      }
    }
    CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
    link = CADisplayLink(target: FilmTick { [weak self] in self?.record($0) }, selector: #selector(FilmTick.fire))
    link?.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
    link?.add(to: .main, forMode: .common)
  }

  isolated deinit {
    link?.invalidate()
    if let observer { CFRunLoopRemoveObserver(CFRunLoopGetMain(), observer, .commonModes) }
  }

  private func record(_ link: CADisplayLink) {
    if shown > 0 {
      work.append(busy * 1000)
      intervals.append((link.timestamp - shown) * 1000)
    }
    busy = 0
    shown = link.timestamp
    guard work.count == 240 else { return }
    let work = work.sorted(), intervals = intervals.sorted()
    report = String(format: "main p50 %.2f p95 %.2f max %.2f ms\nframe p50 %.2f p95 %.2f max %.2f ms",
                    work[120], work[228], work[239], intervals[120], intervals[228], intervals[239])
    print("FILM METER", report.replacingOccurrences(of: "\n", with: " | "))
    self.work.removeAll()
    self.intervals.removeAll()
  }
}

extension View {
  func moodFilmLab(date: Date?, doodle: Doodle?, sideBySide: Bool) -> some View {
    modifier(MoodFilmLab(date: date, doodle: doodle, sideBySide: sideBySide))
  }
}
#endif
