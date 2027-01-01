import SwiftUI

/// The strip in its gate, with the doodle's lines behind the film or its photo in
/// front of it. Drag, flick or tap a frame.
struct MoodFilmStrip: View {
  let doodle: Doodle?
  let reel: FilmReel
  let path: FilmPath
  let showsDoodle: Bool
  let tilt: CGPoint

  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.locale) private var locale
  @GestureState private var dragging = false
  @State private var edgePrint: UIImage?

  var body: some View {
    ZStack {
      DoodlePictureReader(drawing: doodle?.drawingData, size: .card(Int(CANVAS_SIZE * 3))) { display in
        FilmExposure(doodle: doodle, picture: display, reel: reel, path: path,
                     showsDoodle: showsDoodle, tilt: tilt, edgePrint: edgePrint)
          .overlay {
            if case .photo(let picture) = display {
              Image(decorative: picture.photo, scale: 1)
                .resizable()
                .overlay { FilmPhotoLines(mask: picture.lines, reel: reel, pitch: pitch) }
                .frame(width: path.photoSide, height: path.photoSide)
                .clipShape(RoundedRectangle(cornerRadius: 7 * path.scale))
                .opacity(showsDoodle ? 1 : 0)
                .animation(.easeOut(duration: 0.15), value: showsDoodle)
            }
          }
          .opacity(edgePrint == nil ? 0 : 1)
      }
      FilmGate(scale: path.scale, tilt: tilt)
    }
    .contentShape(Rectangle())
    .gesture(drag)
    .onChange(of: dragging) {
      if !dragging { reel.release(velocity: 0, reduceMotion: reduceMotion) }
    }
    .task(id: locale) { edgePrint = FilmPrint.image(locale: locale) }
    .environment(\.layoutDirection, .leftToRight)
    .accessibilityElement(children: .ignore)
    .accessibilityLabel("Mood")
    .accessibilityValue(Text(Mood.title(of: reel.mood)))
    .accessibilityAdjustableAction { direction in
      switch direction {
      case .increment: reel.wind(to: reel.frame + 1, reduceMotion: true)
      case .decrement: reel.wind(to: reel.frame - 1, reduceMotion: true)
      @unknown default: break
      }
    }
  }

  private var pitch: CGFloat { FilmGauge.framePitch * path.scale }

  private var drag: some Gesture {
    DragGesture(minimumDistance: 0)
      .updating($dragging) { _, state, _ in state = true }
      .onChanged { value in
        let frames = -value.translation.width / pitch
        if !reel.travel.held { reel.hold(after: frames) }
        reel.pull(by: frames)
      }
      .onEnded { value in
        if path.covers(y: value.location.y - FilmGauge.stage * path.scale / 2),
           hypot(value.translation.width, value.translation.height) < 6 {
          let middle = path.reach * path.scale
          let frame = path.frame(at: value.location.x - middle - FilmExposure.overhang, position: reel.travel.position)
          reel.wind(to: frame, reduceMotion: reduceMotion)
        } else {
          reel.release(velocity: -value.velocity.width / pitch, reduceMotion: reduceMotion)
        }
      }
  }
}

/// The lines on the photo in the colors of the frames below them.
/// Kept apart from the photo so a drag redraws only the lines.
private struct FilmPhotoLines: View {
  let mask: CGImage
  let reel: FilmReel
  let pitch: CGFloat

  var body: some View {
    Mood.color(of: nil).onPhoto
      .overlay {
        ForEach(Array(Mood.frames.enumerated()), id: \.offset) { index, mood in
          Mood.color(of: mood).onPhoto
            .frame(width: pitch)
            .offset(x: (CGFloat(index) - reel.travel.position) * pitch)
        }
      }
      .mask { Image(decorative: mask, scale: 1).resizable().interpolation(.high) }
  }
}

/// The moving film. Kept apart from the gate so a drag redraws only the film.
private struct FilmExposure: View {
  static let overhang: CGFloat = 8

  let doodle: Doodle?
  let picture: DoodlePicture
  let reel: FilmReel
  let path: FilmPath
  let showsDoodle: Bool
  let tilt: CGPoint
  let edgePrint: UIImage?

  @Environment(\.colorScheme) private var scheme
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

  private var size: CGSize {
    CGSize(width: 2 * (path.reach * path.scale + Self.overhang),
           height: FilmGauge.stage * path.scale)
  }

  var body: some View {
    ZStack {
      Color.white.opacity(0.01)
      if doodle == nil {
        faces
      } else if case .lines = picture {
        DrawingDisplayView(entry: nil, doodle: doodle, displaySize: FilmGauge.doodleSide * path.scale,
                           skipAppearAnimation: true)
          .opacity(showsDoodle ? 1 : 0)
          .animation(.easeOut(duration: 0.15), value: showsDoodle)
      }
    }
    .environment(\.allowsWiggleAnimation, !reduceMotion)
    .frame(width: size.width, height: size.height)
    .compositingGroup()
    .layerEffect(shader, maxSampleOffset: CGSize(width: path.bend * path.scale, height: 24), isEnabled: edgePrint != nil)
  }

  private var faces: some View {
    ZStack {
      ForEach(Array(Mood.frames.enumerated()), id: \.offset) { index, mood in
        if let mood {
          MoodFaceView(mood: mood, side: FilmGauge.doodleSide * path.scale)
            .offset(x: (CGFloat(index) - reel.travel.position) * FilmGauge.framePitch * path.scale)
        }
      }
    }
  }

  private var shader: Shader {
    ShaderLibrary.moodFilm(
      .float2(size), .float(path.scale), .float(reel.travel.position * FilmGauge.framePitch),
      .float2(path.flatReach, path.bend), .float2(tilt), .float(scheme == .dark ? 1 : 0),
      .float(doodle == nil ? 1 : 0), .float(reduceTransparency ? 1 : 0), .float(reel.travel.engagement), .float(0),
      .image(Image(uiImage: edgePrint ?? UIImage())),
      .colorArray(Mood.frames.map(Mood.color)))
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
