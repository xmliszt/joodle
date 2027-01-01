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
    month.alternatives = [second]
    var previews: [ShareCardPreview] = []
    await month.load(in: store) { previews.append($0) }
    try #require(previews.count == 2)
    #expect(Set(previews[0].pictures.keys) == [first])
    #expect(Set(previews[1].pictures.keys) == [first, second])
    var exported: [Data] = []
    previews[0].share(displayed: primary, current: primary) { _ in exported.append(first) }
    previews[0].share(displayed: choice, current: choice) { _ in Issue.record("Shared a pending photo") }
    previews[1].share(displayed: choice, current: choice) { _ in exported.append(second) }
    previews[1].share(displayed: primary, current: primary) { _ in exported.append(first) }
    #expect(exported == [first, second, first])
    previews.removeAll()
    await primary.load(in: store) { previews.append($0) }
    #expect(previews.count == 1)
  }

  @MainActor @Test func leavingTheMonthStopsTheSecondBatchFromReplacingTheNewCard() async throws {
    let store = try store()
    let month = ShareCardPreview.Request(drawings: [], style: .monthGrid, importedAt: nil, alternatives: [Data([2])])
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
}
