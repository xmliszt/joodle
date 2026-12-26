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
/// `joodle://debug/mood-film?mood=good&empty=1&tilt=sway`. Nothing is saved.
private struct MoodFilmLab: ViewModifier {
  let doodle: Doodle?
  let sideBySide: Bool

  @Environment(\.layoutContext) private var layoutContext
  @State private var presented = false
  @State private var mood: FilmMood?
  @State private var empty = false
  @State private var sway = false
  @State private var tilt: CGPoint?

  func body(content: Content) -> some View {
    content
      .moodFilmSheet(isPresented: $presented, doodle: empty ? nil : doodle, mood: mood) { mood = $0 }
      .environment(\.simulatedTilt, tilt)
      .onReceive(NotificationCenter.default.publisher(for: .openMoodFilmFromDebug)) { notification in
        guard (layoutContext.layoutClass == .wide) == sideBySide, let url = notification.object as? URL else { return }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        mood = value("mood").flatMap(FilmMood.init)
        empty = value("empty") == "1"
        sway = value("tilt") == "sway"
        presented = true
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

extension View {
  func moodFilmLab(doodle: Doodle?, sideBySide: Bool) -> some View {
    modifier(MoodFilmLab(doodle: doodle, sideBySide: sideBySide))
  }
}
#endif
