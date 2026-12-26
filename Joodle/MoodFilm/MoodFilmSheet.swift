import SwiftUI

/// A floating sheet that sets one day's mood by winding colored film over its doodle.
struct MoodFilmSheet: View {
  static let widest: CGFloat = 400

  let date: Date
  let doodle: Doodle?
  let onChange: (FilmMood?) -> Void
  let onClose: () -> Void

  @State private var reel: FilmReel
  @State private var saved: FilmMood?
  @State private var light = CGPoint.zero
  @GestureState private var pulled: CGFloat = 0
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.scenePhase) private var scenePhase
#if DEBUG
  @Environment(\.simulatedTilt) private var simulatedTilt
#endif

  init(date: Date, doodle: Doodle?, mood: FilmMood?, onChange: @escaping (FilmMood?) -> Void,
       onClose: @escaping () -> Void) {
    self.date = date
    self.doodle = doodle
    self.onChange = onChange
    self.onClose = onClose
    _reel = State(initialValue: FilmReel(mood: mood))
    _saved = State(initialValue: mood)
  }

  private var sensing: Bool { !reduceMotion && scenePhase == .active }

  private var tilt: CGPoint {
#if DEBUG
    if let simulatedTilt { return simulatedTilt }
#endif
    return sensing ? light : .zero
  }

  var body: some View {
    GeometryReader { proxy in
      let path = FilmPath(sheetWidth: proxy.size.width)
      VStack(spacing: 0) {
        header
        MoodFilmStrip(doodle: doodle, reel: reel, path: path, tilt: tilt)
          .background { FilmLamp(scale: path.scale) }
          .frame(width: proxy.size.width, height: FilmGauge.stage * path.scale)
        FilmCaption(mood: reel.mood)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }
    .background { FilmTable() }
    .background {
      if sensing {
        PouchLight(light: $light)
          .onAppear { MotionManager.shared.startUpdates() }
          .onDisappear { MotionManager.shared.stopUpdates() }
      }
    }
    .offset(y: max(0, pulled))
    .onAppear { reel.onSettle = save }
    .onDisappear { reel.finish() }
    .onChange(of: scenePhase) { if scenePhase != .active { reel.finish() } }
    .accessibilityElement(children: .contain)
    .accessibilityAddTraits(.isModal)
    .accessibilityAction(.escape, onClose)
  }

  static func height(width: CGFloat, captionHeight: CGFloat) -> CGFloat {
    62 + FilmGauge.stage * FilmPath(sheetWidth: width).scale + captionHeight
  }

  private var title: Text {
    let day = CalendarDate.from(date)
    return day.isToday ? Text("How’s today?") : Text(verbatim: day.displayStringWithoutYear)
  }

  private var header: some View {
    VStack(spacing: 2) {
      Capsule()
        .fill(.primary.opacity(0.22))
        .frame(width: 36, height: 5)
        .accessibilityHidden(true)
      HStack {
        Button("Remove") { reel.wind(to: 0, reduceMotion: reduceMotion) }
          .opacity(reel.mood == nil ? 0 : 1)
          .disabled(reel.mood == nil)
          .frame(maxWidth: .infinity, alignment: .leading)
        title
          .font(.appHeadline())
          .fixedSize()
          .accessibilityAddTraits(.isHeader)
        Button("Done", action: onClose)
          .fontWeight(.semibold)
          .frame(maxWidth: .infinity, alignment: .trailing)
      }
      .font(.appSubheadline())
      .buttonStyle(.plain)
      .lineLimit(1)
      .minimumScaleFactor(0.7)
      .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
      .frame(height: 44)
      .padding(.horizontal, 20)
    }
    .padding(.top, 8)
    .frame(height: 62, alignment: .top)
    .contentShape(Rectangle())
    .gesture(DragGesture(coordinateSpace: .global)
      .updating($pulled) { value, state, _ in state = value.translation.height }
      .onEnded { value in
        if value.predictedEndTranslation.height > 140 { onClose() }
      })
  }

  private func save(_ frame: Int) {
    let mood = FilmMood.frames[frame]
    guard mood != saved else { return }
    saved = mood
    onChange(mood)
  }
}

/// The settled mood's face and name, clear of the film so both stay readable.
private struct FilmCaption: View {
  let mood: FilmMood?
  @Environment(\.colorScheme) private var scheme
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @ScaledMetric(relativeTo: .headline) private var side: CGFloat = 26

  var body: some View {
    HStack(spacing: 8) {
      if let mood, let face = FilmFace.doodle(for: mood) {
        mood.ink(in: scheme)
          .frame(width: side, height: side)
          .mask {
            DrawingDisplayView(entry: nil, doodle: face, displaySize: side, strokeMultiplier: FilmFace.strokeMultiplier(side: side),
                               skipAppearAnimation: true)
              .environment(\.allowsWiggleAnimation, !reduceMotion)
              .environment(\.forcesWiggleAnimation, true)
          }
          .id(mood)
      }
      Text(FilmMood.title(of: mood))
        .font(.appHeadline())
        .foregroundStyle(mood == nil ? .secondary : .primary)
    }
    .accessibilityHidden(true)
  }
}

/// The opal lamp set into the table under the gate.
private struct FilmLamp: View {
  let scale: CGFloat
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    let dark = scheme == .dark
    let shape = RoundedRectangle(cornerRadius: 18 * scale, style: .continuous)
    shape
      .fill(RadialGradient(
        colors: dark ? [Color(red: 0.36, green: 0.41, blue: 0.47), Color(red: 0.22, green: 0.26, blue: 0.31)]
          : [.white, Color(red: 0.90, green: 0.94, blue: 0.97)],
        center: UnitPoint(x: 0.44, y: 0.42), startRadius: 10, endRadius: 170 * scale)
        .shadow(.inner(color: .black.opacity(dark ? 0.55 : 0.28), radius: 3, x: 1, y: 2)))
      .overlay {
        shape.strokeBorder(LinearGradient(colors: [.black.opacity(dark ? 0.6 : 0.25), .white.opacity(dark ? 0.2 : 0.9)],
                                          startPoint: .top, endPoint: .bottom), lineWidth: 1)
      }
      .frame(width: 232 * scale, height: 262 * scale)
      .shadow(color: dark ? Color(red: 0.55, green: 0.68, blue: 0.85).opacity(0.22) : .white.opacity(0.85), radius: 22)
      .accessibilityHidden(true)
  }
}

/// The Sticker Pack's surface, cut to a floating sheet.
private struct FilmTable: View {
  @Environment(\.colorScheme) private var scheme

  var body: some View {
    let shape = RoundedRectangle(cornerRadius: 40, style: .continuous)
    StickerSurface(pack: true)
      .clipShape(shape)
      .overlay {
        shape.strokeBorder(LinearGradient(
          colors: [.white.opacity(scheme == .dark ? 0.28 : 0.95), .white.opacity(scheme == .dark ? 0.05 : 0.3)],
          startPoint: .top, endPoint: .bottom), lineWidth: 1)
      }
      .shadow(color: .black.opacity(scheme == .dark ? 0.5 : 0.24), radius: 20, y: 8)
      .shadow(color: .black.opacity(0.14), radius: 2, y: 1)
      .contentShape(shape)
  }
}

private struct MoodFilmPresentation: ViewModifier {
  @Binding var presented: Bool
  let date: Date
  let doodle: Doodle?
  let mood: FilmMood?
  let onChange: (FilmMood?) -> Void

  @Environment(\.layoutContext) private var layoutContext
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @ScaledMetric(relativeTo: .headline) private var captionHeight: CGFloat = 34

  func body(content: Content) -> some View {
    content.overlay {
      GeometryReader { proxy in
        let width = min(MoodFilmSheet.widest, proxy.size.width - 16)
        let foot = max(12, proxy.safeAreaInsets.bottom - 8)
        ZStack(alignment: .bottom) {
          if presented {
            Color.clear
              .contentShape(Rectangle())
              .onTapGesture(perform: close)
              .accessibilityHidden(true)
              .transition(.identity)
            MoodFilmSheet(date: date, doodle: doodle, mood: mood, onChange: onChange, onClose: close)
              .frame(width: width, height: MoodFilmSheet.height(width: width, captionHeight: captionHeight + foot))
              .padding(.bottom, 8)
              .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .offset(y: 60)))
          }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .ignoresSafeArea(edges: .bottom)
        .animation(reduceMotion ? .easeOut(duration: 0.15) : .smooth(duration: 0.34), value: presented)
      }
    }
  }

  private func close() { presented = false }
}

extension View {
  /// Float the mood film over the bottom of this view. `onChange` runs when the strip settles on a new mood.
  func moodFilmSheet(isPresented: Binding<Bool>, date: Date, doodle: Doodle?, mood: FilmMood?,
                     onChange: @escaping (FilmMood?) -> Void) -> some View {
    modifier(MoodFilmPresentation(presented: isPresented, date: date, doodle: doodle, mood: mood, onChange: onChange))
  }
}
