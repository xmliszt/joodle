import SwiftData
import SwiftUI

/// A floating sheet that sets one day's mood by winding colored film over its doodle.
struct MoodFilmSheet: View {
  static let widest: CGFloat = 400
  private static let headerHeight: CGFloat = 62

  let day: CalendarDate
  let doodle: Doodle?
  /// If `true`, the sheet is up. Its film stays without the doodle until then.
  let risen: Bool
  /// Saves a mood, and returns `false` if the day keeps the one it had.
  let onSave: (Mood?) -> Bool
  let onClose: () -> Void

  @State private var reel: FilmReel
  @GestureState private var pulled: CGFloat = 0
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  init(day: CalendarDate, doodle: Doodle?, mood: Mood?, risen: Bool, onClose: @escaping () -> Void,
       onSave: @escaping (Mood?) -> Bool) {
    self.day = day
    self.doodle = doodle
    self.risen = risen
    self.onSave = onSave
    self.onClose = onClose
    _reel = State(initialValue: FilmReel(mood: mood))
  }

  var body: some View {
    GeometryReader { proxy in
      let path = FilmPath(sheetWidth: proxy.size.width)
      VStack(spacing: 0) {
        header
        MoodFilmStage(doodle: doodle, reel: reel, path: path, showsDoodle: risen)
          .frame(width: proxy.size.width, height: FilmGauge.stage * path.scale)
        FilmCaption(mood: reel.mood)
          .frame(maxWidth: .infinity, maxHeight: .infinity)
      }
    }
    .background { FilmTable() }
    .offset(y: max(0, pulled))
    .interactionSounds()
    .onAppear { reel.onSave = onSave }
    .onDisappear {
      reel.finish()
      // The callback holds this view's state, and so the reel.
      reel.onSave = nil
    }
    .accessibilityElement(children: .contain)
    .accessibilityAddTraits(.isModal)
    .accessibilityAction(.escape, onClose)
  }

  static func height(width: CGFloat, captionHeight: CGFloat) -> CGFloat {
    headerHeight + FilmGauge.stage * FilmPath(sheetWidth: width).scale + captionHeight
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
        MoodDayTitle(day: day)
          .fixedSize()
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
    .frame(height: Self.headerHeight, alignment: .top)
    .contentShape(Rectangle())
    .gesture(DragGesture(coordinateSpace: .global)
      .updating($pulled) { value, state, _ in state = value.translation.height }
      .onEnded { value in
        if value.predictedEndTranslation.height > 140 { onClose() }
      })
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

private struct DayMoodSheet: ViewModifier {
  private static let bottomMargin: CGFloat = 8
  private static let rise = Animation.smooth(duration: 0.34)

  @Binding var day: CalendarDate?
  let doodle: Doodle?
  let panel: CGRect?

  @State private var opened: MoodSheetDay?
  @State private var risen = false
  @State private var frame: CGRect?
  /// Counts the times the sheet opened or closed.
  @State private var turn = 0
  @State private var saveFailed = false
  @Environment(\.modelContext) private var modelContext
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @ScaledMetric(relativeTo: .headline) private var captionHeight: CGFloat = 34

  func body(content: Content) -> some View {
    content.environment(\.moodSheetFrame, frame).overlay {
      GeometryReader { proxy in
        let area = panel ?? CGRect(origin: .zero, size: proxy.size)
        let width = min(MoodFilmSheet.widest, area.width - 16)
        let foot = max(12, proxy.safeAreaInsets.bottom - 8)
        let height = MoodFilmSheet.height(width: width, captionHeight: captionHeight + foot)
        let window = proxy.frame(in: .global)
        let place = CGRect(
          x: window.minX + area.midX - width / 2,
          y: window.maxY + proxy.safeAreaInsets.bottom - Self.bottomMargin - height, width: width, height: height)
        ZStack(alignment: .bottom) {
          if let opened {
            Color.clear
              .contentShape(Rectangle())
              .onTapGesture(perform: close)
              .accessibilityHidden(true)
              .transition(.identity)
            MoodFilmSheet(
              day: opened.day, doodle: doodle, mood: opened.mood, risen: risen, onClose: close
            ) { mood in
              let kept = DayMood.savePicked(mood, on: opened.day, in: modelContext)
              saveFailed = !kept
              return kept
            }
              .hidesFeatureTips()
              .id(opened.day)
              .frame(width: width, height: height)
              .padding(.bottom, Self.bottomMargin)
              .offset(x: area.midX - proxy.size.width / 2)
              // Without it, a view replaced or redrawn inside the sheet ignores the running transition.
              .geometryGroup()
              .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .offset(y: 60)))
          }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .ignoresSafeArea(edges: .bottom)
        .onChange(of: opened == nil ? nil : place) { _, place in
          withAnimation(reduceMotion ? nil : Self.rise) { frame = place }
        }
      }
    }
    .onChange(of: day, initial: true, open)
    .moodSaveAlert(isPresented: $saveFailed)
  }

  private func open() {
    let next = day.flatMap { MoodSheetDay($0, in: modelContext) }
    turn += 1
    let current = turn
    if next == nil { close() } else { risen = false }
    withAnimation(
      reduceMotion ? .easeOut(duration: 0.15) : Self.rise, completionCriteria: .removed
    ) {
      opened = next
    } completion: {
      if turn == current { risen = true }
    }
  }

  private func close() { day = nil }
}

extension View {
  /// Float the mood film over the bottom of this view while `day` is set. Every
  /// stop of the film saves that day's mood. A future day is set back to `nil`.
  /// - Parameter panel: The part of this view to center the sheet on, `nil` for all of it.
  func moodSheet(day: Binding<CalendarDate?>, doodle: Doodle?, over panel: CGRect? = nil) -> some View {
    modifier(DayMoodSheet(day: day, doodle: doodle, panel: panel))
  }
}

#Preview {
  @Previewable @State var day: CalendarDate? = .today()

  Color.backgroundColor
    .ignoresSafeArea()
    .onTapGesture { day = .today() }
    .moodSheet(day: $day, doodle: nil)
    .modelContainer(for: [DayEntry.self, DayMood.self], inMemory: true)
}
