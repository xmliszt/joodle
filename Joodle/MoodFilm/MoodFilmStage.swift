import SwiftUI

/// The film strip in its gate, lit from below and by the light the phone is tilted to.
struct MoodFilmStage: View {
  let doodle: Doodle?
  let reel: FilmReel
  let path: FilmPath
  var showsDoodle = true

  @State private var light = CGPoint.zero
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.scenePhase) private var scenePhase

  private var sensing: Bool { !reduceMotion && scenePhase == .active }

  var body: some View {
    MoodFilmStrip(
      doodle: doodle, reel: reel, path: path, showsDoodle: showsDoodle, tilt: sensing ? light : .zero)
      .background { FilmLight(scale: path.scale) }
      .background {
        if sensing {
          PouchLight(light: $light)
            .onAppear { MotionManager.shared.startUpdates() }
            .onDisappear { MotionManager.shared.stopUpdates() }
        }
      }
      .onDisappear { reel.finish() }
      .onChange(of: scenePhase) { if scenePhase != .active { reel.finish() } }
  }
}

/// "How's today?" for today, the date for any other day.
struct MoodDayTitle: View {
  let day: CalendarDate

  var body: some View {
    (day.isToday ? Text("How’s today?") : Text(verbatim: day.displayStringWithoutYear))
      .font(.appHeadline())
      .accessibilityAddTraits(.isHeader)
  }
}

/// The settled mood's face and name, clear of the film so both stay readable.
struct FilmCaption: View {
  let mood: Mood?
  @ScaledMetric(relativeTo: .headline) private var side: CGFloat = 26

  var body: some View {
    HStack(spacing: 8) {
      if let mood {
        MoodFaceView(mood: mood, side: side)
          .id(mood)
      }
      Text(Mood.title(of: mood))
        .font(.appHeadline())
        .foregroundStyle(mood == nil ? .secondary : .primary)
    }
    .accessibilityHidden(true)
  }
}

/// The light under the film in the gate. It stops beneath the film's edges and
/// fades out along its length, so it has no edge of its own.
private struct FilmLight: View {
  let scale: CGFloat
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    let dark = scheme == .dark
    Rectangle()
      .fill(RadialGradient(
        colors: dark ? [Color(red: 0.36, green: 0.41, blue: 0.47), Color(red: 0.22, green: 0.26, blue: 0.31)]
          : [.white, Color(red: 0.90, green: 0.94, blue: 0.97)],
        center: UnitPoint(x: 0.46, y: 0.4), startRadius: 10, endRadius: 170 * scale))
      .mask {
        LinearGradient(stops: [
          .init(color: .clear, location: 0), .init(color: .black.opacity(0.35), location: 0.09),
          .init(color: .black, location: 0.2), .init(color: .black, location: 0.8),
          .init(color: .black.opacity(0.35), location: 0.91), .init(color: .clear, location: 1)
        ], startPoint: .leading, endPoint: .trailing)
      }
      .frame(width: 330 * scale, height: (FilmGauge.height - 8) * scale)
      .accessibilityHidden(true)
  }
}
