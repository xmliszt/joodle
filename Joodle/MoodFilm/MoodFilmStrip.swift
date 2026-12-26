import SwiftUI

/// The strip, its gate and the doodle behind them. Drag, flick or tap a frame.
struct MoodFilmStrip: View {
  let doodle: Doodle?
  let reel: FilmReel
  let path: FilmPath
  let tilt: CGPoint

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.locale) private var locale
  @GestureState private var dragging = false
  @State private var print: UIImage?

  var body: some View {
    ZStack {
      FilmExposure(doodle: doodle, reel: reel, path: path, tilt: tilt, print: print)
      FilmGate(scale: path.scale, tilt: tilt)
    }
    .contentShape(Rectangle())
    .gesture(drag)
    .onChange(of: dragging) {
      if !dragging { reel.release(velocity: 0, reduceMotion: reduceMotion) }
    }
    .task(id: locale) { print = FilmPrint.image(locale: locale) }
    .environment(\.layoutDirection, .leftToRight)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Mood")
    .accessibilityValue(Text(FilmMood.title(of: reel.mood)))
    .accessibilityAdjustableAction { direction in
      switch direction {
      case .increment: reel.wind(to: reel.travel.frame + 1, reduceMotion: true)
      case .decrement: reel.wind(to: reel.travel.frame - 1, reduceMotion: true)
      @unknown default: break
      }
    }
  }

  private var pitch: CGFloat { FilmGauge.framePitch * path.scale }

  private var drag: some Gesture {
    DragGesture(minimumDistance: 0)
      .updating($dragging) { _, state, _ in state = true }
      .onChanged { value in
        if !reel.travel.held { reel.hold() }
        reel.pull(by: -value.translation.width / pitch)
      }
      .onEnded { value in
        if path.covers(y: value.location.y - FilmGauge.stage * path.scale / 2),
           hypot(value.translation.width, value.translation.height) < 6 {
          let middle = (path.flatReach + path.bend) * path.scale
          let frame = path.frame(at: value.location.x - middle - FilmExposure.overhang, position: reel.travel.position)
          reel.wind(to: frame, reduceMotion: reduceMotion)
        } else {
          reel.release(velocity: -value.velocity.width / pitch, reduceMotion: reduceMotion)
        }
      }
  }
}

/// The moving film. Kept apart from the gate so a drag redraws only the film.
private struct FilmExposure: View {
  static let overhang: CGFloat = 8

  let doodle: Doodle?
  let reel: FilmReel
  let path: FilmPath
  let tilt: CGPoint
  let print: UIImage?

  @Environment(\.colorScheme) private var scheme
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

  private var size: CGSize {
    CGSize(width: 2 * ((path.flatReach + path.bend) * path.scale + Self.overhang),
           height: FilmGauge.stage * path.scale)
  }

  var body: some View {
    ZStack {
      Color.white.opacity(0.01)
      if let doodle {
        DrawingDisplayView(entry: nil, doodle: doodle, displaySize: FilmGauge.doodleSide * path.scale,
                           skipAppearAnimation: true)
      } else {
        faces
      }
    }
    .environment(\.allowsWiggleAnimation, !reduceMotion)
    .frame(width: size.width, height: size.height)
    .compositingGroup()
    .layerEffect(shader, maxSampleOffset: CGSize(width: path.bend * path.scale, height: 24), isEnabled: print != nil)
    .opacity(print == nil ? 0 : 1)
  }

  private var faceSide: CGFloat { FilmGauge.doodleSide * path.scale }

  private var faces: some View {
    ZStack {
      ForEach(Array(FilmMood.frames.enumerated()), id: \.offset) { index, mood in
        if let mood, let face = FilmFace.doodle(for: mood) {
          DrawingDisplayView(entry: nil, doodle: face, displaySize: faceSide,
                             strokeMultiplier: FilmFace.strokeMultiplier(side: faceSide), skipAppearAnimation: true)
            .offset(x: (CGFloat(index) - reel.travel.position) * FilmGauge.framePitch * path.scale)
        }
      }
    }
    .environment(\.forcesWiggleAnimation, true)
  }

  private var shader: Shader {
    ShaderLibrary.moodFilm(
      .float2(size), .float(path.scale), .float(reel.travel.position * FilmGauge.framePitch),
      .float2(path.flatReach, path.bend), .float2(tilt), .float(scheme == .dark ? 1 : 0),
      .float(doodle == nil ? 1 : 0), .float(reduceTransparency ? 1 : 0), .float(reel.travel.engagement),
      .image(Image(uiImage: print ?? UIImage())),
      .colorArray(FilmMood.frames.map { FilmMood.ink(of: $0, in: scheme) }))
  }
}

private struct FilmGate: View {
  let scale: CGFloat
  let tilt: CGPoint
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    let size = CGSize(width: 206 * scale, height: FilmGauge.stage * scale)
    Rectangle()
      .fill(ShaderLibrary.moodGate(.float2(size), .float(scale), .float2(tilt), .float(scheme == .dark ? 1 : 0)))
      .frame(width: size.width, height: size.height)
      .shadow(color: .black.opacity(0.38), radius: 1.4, x: 0.8, y: 1.6)
      .shadow(color: .black.opacity(0.30), radius: 5, x: 2, y: 5)
      .allowsHitTesting(false)
  }
}
