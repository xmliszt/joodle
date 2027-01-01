import SwiftUI
import Testing
@testable import Joodle

extension DoodlePhotoTests {
  @MainActor @Test func theSheetKeepsTheSelectedDoodleForItsDateOnly() {
    let entry = DayEntry(body: "", calendarDate: day, drawingData: Data([1]))
    entry.appendDoodle(drawingData: Data([2]), thumbnail20: nil, thumbnail200: nil)
    let other = DayEntry(body: "", calendarDate: "2026-12-23", drawingData: Data([3]))
    let choices = ShareDoodleChoices()
    choices.choose(1, in: entry)
    for style in [ShareCardStyle.weekGrid, .monthGrid, .weekMoodDoodles, .monthMoodDoodles] {
      let entries = choices.entries(for: style, week: [entry], month: [entry, other])
      #expect(entries.first?.drawingData == Data([2]))
    }
    choices.choose(2, in: entry)
    #expect(choices.index(in: entry) == 1)
    #expect(choices.index(in: other) == 0)
    withObservationTracking {
      _ = choices.index(in: entry)
    } onChange: {
      Issue.record("Changing a different date refreshed this day")
    }
    choices.choose(0, in: other)
    #expect(entry.drawingData == Data([1]))
    #expect(ShareDoodleChoices().entry(for: entry).drawingData == Data([1]))
  }

  @MainActor @Test func deletingADoodleKeepsTheChoiceByIDOrReturnsToTheFirst() {
    let entry = DayEntry(body: "", calendarDate: day, drawingData: Data([1]))
    entry.appendDoodle(drawingData: Data([2]), thumbnail20: nil, thumbnail200: nil)
    entry.appendDoodle(drawingData: Data([3]), thumbnail20: nil, thumbnail200: nil)
    let choices = ShareDoodleChoices()
    choices.choose(2, in: entry)
    entry.removeDoodle(at: 1)
    #expect(choices.entry(for: entry).drawingData == Data([3]))
    entry.removeDoodle(at: 1)
    #expect(choices.entry(for: entry).drawingData == Data([1]))
  }

  @MainActor @Test(arguments: [ShareCardStyle.weekGrid, .monthMoodDoodles])
  func theExportContainsTheChosenPictureOnly(style: ShareCardStyle) async throws {
    let store = try store()
    let first = try savedDrawing(.kept, color: [255, 0, 0], in: store)
    let second = try savedDrawing(.kept, color: [0, 0, 255], in: store)
    let entry = DayEntry(body: "", calendarDate: day, drawingData: first)
    entry.appendDoodle(drawingData: second, thumbnail20: nil, thumbnail200: nil)
    let choices = ShareDoodleChoices()
    choices.choose(1, in: entry)
    let entries = choices.entries(for: style, week: [entry], month: [entry])
    let pictures = await ShareCardPicture.load([first, second], for: style, in: store)
    let renderer = ShareCardRenderer.shared
    let image = if style.isWeekStyle {
      renderer.renderWeekGridCard(
        style: style, year: day.year, weekStartDate: day.displayDate, startOfWeek: "monday",
        entries: entries, moods: nil, pictures: pictures, colorScheme: .light, showWatermark: false)
    } else {
      renderer.renderMonthGridCard(
        style: style, year: day.year, month: day.month, startOfWeek: "monday", entries: entries,
        moods: style.moods(from: [day.dateString: .good]), pictures: pictures, colorScheme: .light, showWatermark: false)
    }
    let file = try #require(image?.cgImage)
    #expect(try file.pixelCount(of: [0, 0, 255]) > 1_000)
    #expect(try file.pixelCount(of: [255, 0, 0]) == 0)
  }
  @MainActor @Test func theGridShowsTheFirstPicturesBeforePreparingTheRest() async throws {
    let store = try store()
    let first = try savedDrawing(.kept, color: [255, 0, 0], in: store)
    let second = try savedDrawing(.kept, color: [0, 0, 255], in: store)
    let primary = ShareCardPreview.Request(drawings: [first], style: .monthGrid, importedAt: nil)
    let choice = ShareCardPreview.Request(drawings: [second], style: .monthGrid, importedAt: nil)
    var month = primary
    let moved = Doodle(drawingData: second)
    month.grid = [[Doodle(drawingData: first), moved], [Doodle(drawingData: first)]]
    var previews: [ShareCardPreview] = []
    await month.load(in: store) { previews.append($0) }
    try #require(previews.count == 2)
    #expect(Set(previews[0].pictures.keys) == [first])
    #expect(Set(previews[1].pictures.keys) == [first, second])
    var exported: [Data] = []
    previews[0].share(displayed: primary, current: primary) { _ in exported.append(first) }
    previews[0].share(displayed: month, current: month, selected: choice.drawings) { _ in Issue.record("Shared a pending photo") }
    previews[1].share(displayed: month, current: month, selected: [second]) { _ in exported.append(second) }
    var updated = month
    updated.grid[0].removeLast()
    updated.grid[1].append(moved)
    previews[1].share(displayed: month, current: updated, selected: [first]) { _ in
      Issue.record("Shared before the preview showed a doodle moving to another day")
    }
    previews[1].share(displayed: primary, current: primary) { _ in exported.append(first) }
    #expect(exported == [first, second, first])
    previews.removeAll()
    await primary.load(in: store) { previews.append($0) }
    #expect(previews.count == 1)
  }

  @MainActor @Test func leavingTheMonthStopsTheSecondBatchFromReplacingTheNewCard() async throws {
    let store = try store()
    let month = ShareCardPreview.Request(
      drawings: [Data([1])], style: .monthGrid, importedAt: nil,
      grid: [[Doodle(drawingData: Data([1])), Doodle(drawingData: Data([2]))]])
    let count = await Task { @MainActor in
      var updates = 0
      await month.load(in: store) { _ in
        updates += 1
        withUnsafeCurrentTask { $0?.cancel() }
      }
      return updates
    }.value
    #expect(count == 1)
  }

  @MainActor @Test func onlyTheSelectedDoodleGridHintsAtTheFirstDayWithAChoice() {
    let one = DayEntry(body: "", calendarDate: "2026-12-01", drawingData: Data([1]))
    let multi = DayEntry(body: "", calendarDate: day, drawingData: Data([2]))
    multi.appendDoodle(drawingData: Data([3]), thumbnail20: nil, thumbnail200: nil)
    let month = [one, multi]
    for style in ShareCardStyle.allCases {
      let eligible = [ShareCardStyle.weekGrid, .weekMoodDoodles, .monthGrid, .monthMoodDoodles].contains(style)
      #expect(style.hasDoodleChoices == eligible)
      #expect(ShareDoodleHint.date(for: style, selected: style, week: month, month: month) == (eligible ? multi.dateString : nil))
    }
    #expect(ShareDoodleHint.date(for: .monthGrid, selected: .monthMoodDoodles, week: [], month: month) == nil)
    let choices = ShareDoodleChoices()
    choices.choose(1, in: multi)
    #expect(choices.entries(for: .minimal, week: [], month: month, day: multi).first === multi)
  }

  @Test func theHintRunsThreeTimesAndSkipsReducedMotion() {
    var count = 0
    let skipped = ShareDoodleHint.begin(count: &count, reduced: true)
    #expect(!skipped)
    #expect(count == 0)
    let visits = (0..<4).map { _ in ShareDoodleHint.begin(count: &count, reduced: false) }
    #expect(visits == [true, true, true, false])
    #expect(count == 3)
  }
  @MainActor @Test func theReelWaitsForHiddenPicturesUnlessTouched() async throws {
    let entry = DayEntry(body: "", calendarDate: day, drawingData: Data([1]))
    entry.appendDoodle(drawingData: Data([2]), thumbnail20: nil, thumbnail200: nil)
    entry.appendDoodle(drawingData: Data([3]), thumbnail20: nil, thumbnail200: nil)
    let choices = ShareDoodleChoices()
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    var seen = Set<Data>()
    let cell = ShareDoodleCell(entry: entry, side: 40) { page in
      Color.blue.onAppear { if let data = page?.drawingData { seen.insert(data) } }
    }
    .shareDoodles(choices, for: .weekGrid, prepared: [Data([2])])
    .defaultAppStorage(defaults)
    let host = try HostedView(cell, size: CGSize(width: 40, height: 40))
    defer { host.close() }
    try await Task.sleep(for: .milliseconds(200))
    #expect(seen == [Data([1]), Data([2])])
    let pan = try #require(host.window.doodlePans.first)
    let delegate = try #require(pan.pan.delegate)
    #expect(delegate.gestureRecognizerShouldBegin?(pan.pan) == false)
    pan.handle(.began, -12, 0)
    try await Task.sleep(for: .milliseconds(200))
    #expect(seen.contains(Data([3])))
    pan.handle(.began, -12, 0)
    #expect(choices.moving.count == 1)
    pan.handle(.ended, -22, 0)
    #expect(!choices.moving.isEmpty)
    try await Task.sleep(for: .milliseconds(700))
    #expect(choices.moving.isEmpty)
    #expect(choices.index(in: entry) == 1)
    pan.handle(.began, -12, 0)
    #expect(choices.moving.count == 1)
    entry.removeDoodle(at: 2)
    entry.removeDoodle(at: 1)
    try await Task.sleep(for: .milliseconds(200))
    #expect(host.window.doodlePans.isEmpty)
    #expect(choices.moving.isEmpty)
  }

  @MainActor @Test func onlyDaysWithChoicesCaptureAPanAndOnlyOneHints() async throws {
    let one = DayEntry(body: "", calendarDate: day, drawingData: Data([1]))
    let two = DayEntry(body: "", calendarDate: "2026-12-23", drawingData: Data([2]))
    two.appendDoodle(drawingData: Data([3]), thumbnail20: nil, thumbnail200: nil)
    let three = DayEntry(body: "", calendarDate: "2026-12-24", drawingData: Data([4]))
    three.appendDoodle(drawingData: Data([5]), thumbnail20: nil, thumbnail200: nil)
    three.appendDoodle(drawingData: Data([6]), thumbnail20: nil, thumbnail200: nil)
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let choices = ShareDoodleChoices()
    let cells = HStack {
      ShareDoodleCell(entry: nil, side: 40) { _ in Color.clear }
      ShareDoodleCell(entry: one, side: 40) { _ in Color.red }
      ShareDoodleCell(entry: two, side: 40) { _ in Color.green }
      ShareDoodleCell(entry: three, side: 40) { _ in Color.blue }
      ShareDoodleCell(entry: two, side: 40) { _ in Color.gray }
        .shareDoodles(choices, for: .monthMoodFaces, prepared: [])
    }
    .shareDoodles(choices, for: .monthGrid, prepared: [])
    .environment(\.shareDoodleHint, two.dateString)
    .defaultAppStorage(defaults)
    let host = try HostedView(cells, size: CGSize(width: 310, height: 80))
    defer { host.close() }
    try await Task.sleep(for: .seconds(1))
    #expect(host.window.doodlePans.count == 2)
    #expect(defaults.integer(forKey: "share_doodle_hints") == 1)
    let pan = try #require(host.window.doodlePans.first)
    choices.choose(1, in: two)
    choices.choose(1, in: three)
    try await Task.sleep(for: .milliseconds(120))
    pan.handle(.began, -20, 0)
    #expect(choices.moving.count == 1)
    pan.handle(.cancelled, -20, 0)
    try await Task.sleep(for: .milliseconds(700))
    #expect(choices.moving.isEmpty)
    #expect(choices.index(in: two) == 1)
    #expect(choices.index(in: three) == 1)
    #expect(defaults.integer(forKey: "share_doodle_hints") == 3)
  }
}

struct ShareDoodleDragTests {
  @Test func onlyVerticalSwipesTurnADoodle() {
    #expect(ShareDoodleDrag.vertical(CGPoint(x: 1, y: -2)))
    #expect(!ShareDoodleDrag.vertical(CGPoint(x: -2, y: 1)))
    #expect(!ShareDoodleDrag.vertical(CGPoint(x: 1, y: 1)))
  }

  @Test func voiceOverCanChooseBothNeighbors() {
    let drag = ShareDoodleDrag(index: 1, count: 3)
    #expect(drag.adjusted(.increment) == 2)
    #expect(drag.adjusted(.decrement) == 0)
  }

  @Test func reducedMotionChangesTheDoodleWithoutRolling() {
    let drag = ShareDoodleDrag(index: 0, count: 2, reduced: true)
    #expect(drag.offset(pages: -0.6) == 0)
    #expect(drag.target(pages: -0.6, velocity: 0) == 1)
    #expect(drag.animation == nil)
  }

  @Test func aDragTracksTheFingerAndGivesAtTheEnds() {
    let first = ShareDoodleDrag(index: 0, count: 3)
    let last = ShareDoodleDrag(index: 2, count: 3)
    #expect(first.animation != nil)
    #expect(first.offset(pages: -0.5) == -0.5)
    #expect(last.offset(pages: 0.5) == 0.5)
    #expect((0.01...0.25).contains(first.offset(pages: 2)))
    #expect((-0.25 ... -0.01).contains(last.offset(pages: -2)))
    #expect(first.target(pages: 1, velocity: 0) == 0)
    #expect(last.target(pages: -1, velocity: 0) == 2)
    #expect(first.target(pages: -2, velocity: 0) == 1)
    #expect(last.target(pages: 2, velocity: 0) == 1)
    #expect(first.target(pages: -0.1, velocity: -5) == 1)
    #expect(first.target(pages: -0.1, velocity: 0) == 0)
  }
}

extension UIView {
  var doodlePans: [ShareDoodlePan.Coordinator] {
    let pans = gestureRecognizers?.compactMap { $0.delegate as? ShareDoodlePan.Coordinator } ?? []
    return pans + subviews.flatMap(\.doodlePans)
  }
}
