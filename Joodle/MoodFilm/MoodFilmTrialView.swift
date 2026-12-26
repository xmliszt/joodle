import SwiftData
import SwiftUI

/// Internal screen that opens the mood film on a chosen day. Nothing is saved.
struct MoodFilmTrialView: View {
  @Environment(\.modelContext) private var modelContext
  @AppStorage("mood_film_trial_meter") private var metered = false
  @State private var drawn: Date?
  @State private var empty: Date?
  @State private var picked = Calendar.current.date(byAdding: .day, value: -1, to: .now) ?? .now

  var body: some View {
    Form {
      Section {
        Label {
          Text(verbatim: "This is a test. Nothing is saved. Your journal, backups and widgets don’t change, and the moods you pick are gone when you close the app.")
        } icon: {
          Image(systemName: "lock")
        }
        if !UserPreferences.shared.enableHaptic {
          Label {
            Text(verbatim: "Haptic feedback is off in Joodle’s settings, so the film won’t click.")
          } icon: {
            Image(systemName: "exclamationmark.triangle")
          }
        }
      }
      Section {
        row("Today", date: .now)
        if let drawn { row("Past day with a doodle", date: drawn) }
        if let empty { row("Past day without a doodle", date: empty) }
      } header: {
        Text(verbatim: "Open the film on")
      }
      Section {
        DatePicker(selection: $picked, in: ...Date.now, displayedComponents: .date) { Text(verbatim: "Any day") }
        Button { open(picked) } label: { Text(verbatim: "Open this day") }
      }
      Section {
        Toggle(isOn: $metered) { Text(verbatim: "Frame meter") }
      } footer: {
        Text(verbatim: "Shows the refresh rate, frame interval and main-thread time while the film moves. Low Power Mode limits the display to 60 Hz.")
      }
    }
    .navigationTitle(Text(verbatim: "Mood Film"))
    .navigationBarTitleDisplayMode(.inline)
    .onAppear(perform: findDays)
  }

  private func row(_ title: String, date: Date) -> some View {
    Button { open(date) } label: {
      LabeledContent {
        Text(date, format: .dateTime.day().month().year())
      } label: {
        Text(verbatim: title).foregroundStyle(Color.primary)
      }
    }
  }

  private func open(_ date: Date) {
    NotificationCenter.default.post(name: .openMoodFilmTrial, object: date)
  }

  private func findDays() {
    var latest = FetchDescriptor<DayEntry>(sortBy: [SortDescriptor(\.dateString, order: .reverse)])
    let today = CalendarDate.today().dateString
    latest.predicate = #Predicate { $0.dateString < today }
    latest.fetchLimit = 120
    let entries = (try? modelContext.fetch(latest)) ?? []
    let days = Set(entries.filter { !$0.doodles.isEmpty }.map(\.dateString))
    drawn = days.max().flatMap { CalendarDate(dateString: $0)?.displayDate }
    empty = (1...120).lazy
      .compactMap { Calendar.current.date(byAdding: .day, value: -$0, to: .now) }
      .first { !days.contains(CalendarDate.from($0).dateString) }
  }
}

private extension Notification.Name {
  static let openMoodFilmTrial = Notification.Name("openMoodFilmTrial")
}

/// Holds the picker over the real day panel for `MoodFilmTrialView`.
private struct MoodFilmTrial: ViewModifier {
  let date: Date?
  let doodle: Doodle?
  let sideBySide: Bool
  @Binding var navigation: CalendarNavigation?

  @Environment(\.layoutContext) private var layoutContext
  @AppStorage("mood_film_trial_meter") private var metered = false
  @State private var presented = false
  @State private var moods: [String: FilmMood] = [:]
  @State private var meter: FilmMeter?

  private var day: String { CalendarDate.from(date ?? .now).dateString }

  func body(content: Content) -> some View {
    content
      .moodFilmSheet(isPresented: $presented, date: date ?? .now, doodle: doodle, mood: moods[day]) { moods[day] = $0 }
      .overlay(alignment: .top) {
        if presented {
          VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: "Test only. Nothing is saved.").fontWeight(.semibold)
            if let meter { FilmMeterReport(meter: meter) }
          }
          .font(.system(size: 12, design: .monospaced))
          .padding(10)
          .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
          .padding(.top, 8)
          .allowsHitTesting(false)
        }
      }
      .onReceive(NotificationCenter.default.publisher(for: .openMoodFilmTrial)) { notification in
        guard (layoutContext.layoutClass == .wide) == sideBySide, let date = notification.object as? Date else { return }
        NavigationHelper.navigate(CalendarNavigation(date: date), selection: $navigation)
        Task {
          try? await Task.sleep(for: .seconds(1.4))
          meter = metered ? FilmMeter() : nil
          FilmReel.meter = meter
          presented = true
        }
      }
      .onChange(of: presented) {
        if !presented {
          FilmReel.meter = nil
          meter = nil
        }
      }
  }
}

private struct FilmMeterReport: View {
  let meter: FilmMeter

  var body: some View {
    Text(verbatim: "Screen max \(UIScreen.main.maximumFramesPerSecond) Hz"
      + (ProcessInfo.processInfo.isLowPowerModeEnabled ? ", Low Power Mode on" : ""))
    if meter.summaries.isEmpty { Text(verbatim: "Drag the film") }
    ForEach(FilmMeter.Phase.allCases, id: \.self) { phase in
      if let summary = meter.summaries[phase], !summary.intervals.isEmpty {
        Text(verbatim: (phase == .drag ? "Dragging" : "Coasting")
          + String(format: "  %.0f Hz", summary.refreshRate))
        Text(verbatim: line("frame", summary.intervals, in: summary))
        Text(verbatim: line("main ", summary.work, in: summary))
      }
    }
    if !meter.summaries.isEmpty { Text(verbatim: "ms: typical / slowest 5% / worst").foregroundStyle(.secondary) }
  }

  private func line(_ name: String, _ values: [Double], in summary: FilmMeter.Summary) -> String {
    String(format: "  \(name) %5.1f /%5.1f /%5.1f", summary.at(0.5, of: values), summary.at(0.95, of: values),
           values.last ?? 0)
  }
}

extension View {
  func moodFilmTrial(date: Date?, doodle: Doodle?, sideBySide: Bool,
                     navigation: Binding<CalendarNavigation?>) -> some View {
    modifier(MoodFilmTrial(date: date, doodle: doodle, sideBySide: sideBySide, navigation: navigation))
  }
}
