import SwiftData
import SwiftUI
import Testing
@testable import Joodle

extension DoodlePhotoTests {
  @MainActor @Test func anOpenDayFollowsAPhotoSavedAndDeletedByAnotherContext() async throws {
    let store = try store()
    let bytes = try drawing(PhotoLink(photoID: kept.photoID, role: .kept, ink: .black))
    let writer = ModelContext(store)
    writer.insert(DayEntry(body: "", calendarDate: day, drawingData: bytes))
    try writer.save()
    let view = FinishedDoodle(drawing: bytes, side: 80, size: .card(240)) {
      Color.red.frame(width: 80, height: 80)
    }
    .modifier(PhotoSourcesReader())
    .modelContainer(store)
    let host = try HostedView(view, size: CGSize(width: 80, height: 80))
    defer { host.close() }

    func waitForColor(red: Bool) async throws {
      for _ in 0..<50 {
        try await Task.sleep(for: .milliseconds(50))
        let pixel = try host.image().pixel(atX: 40, y: 20)
        if pixel[1] < 10 && (red ? pixel[0] > 240 : pixel[0] < 10) { return }
      }
      Issue.record("The day did not show the expected \(red ? "fallback" : "photo")")
    }

    try await waitForColor(red: true)
    let other = ModelContext(store)
    let jpeg = try DoodlePhotoJPEG(square: square(120)).data
    let photo = DoodlePhoto(photoID: kept.photoID, imageData: jpeg, createdAt: .now, role: "kept")
    other.insert(photo)
    try other.save()
    try await waitForColor(red: false)
    other.delete(photo)
    try other.save()
    try await waitForColor(red: true)
  }
}

private final class PhotoPage: ObservableObject {
  @Published var index = 0
}

private struct OpenPhotoDay: View {
  let entry: DayEntry
  @ObservedObject var page: PhotoPage

  var body: some View {
    let item = DateItem(id: entry.dateString, date: entry.displayDate)
    YearGridView(
      year: 2026, dotsSpacing: 46, horizontalPadding: 40, items: [item], entries: [entry],
      highlightedItemId: nil, selectedItemId: item.id, isInMoveMode: false,
      moveSourceDateString: nil, selectedDoodleIndex: page.index
    )
    .padding(.top, 60)
  }
}

extension DoodlePhotoTests {
  @MainActor @Test func theRaisedCalendarDayShowsThePageOpenBelowIt() async throws {
    let store = try store()
    let context = ModelContext(store)
    var link = PhotoLink(role: .kept, ink: .white)
    let entry = DayEntry(body: "", calendarDate: day, drawingData: try drawing(link))
    link.radians = .pi
    let rotated = try drawing(link)
    #expect(entry.appendDoodle(drawingData: rotated, thumbnail20: nil, thumbnail200: nil))
    let jpeg = try DoodlePhotoJPEG(square: square(120)).data
    context.insert(DoodlePhoto(photoID: link.photoID, imageData: jpeg, createdAt: .now, role: "kept"))
    context.insert(entry)
    try context.save()
    let page = PhotoPage()
    let view = OpenPhotoDay(entry: entry, page: page)
      .modifier(PhotoSourcesReader())
      .modelContainer(store)
    let host = try HostedView(view, size: CGSize(width: 402, height: 130))
    defer { host.close() }
    let column = CalendarGridHelper.leadingEmptySlots(for: 2026, startOfWeek: UserPreferences.shared.startOfWeek)
    let x = 43 + column * 52
    try await Task.sleep(for: .seconds(1.4))
    for index in [0, 1, 0, 1] {
      page.index = index
      try await Task.sleep(for: .milliseconds(150))
      let image = try host.image()
      let top = try image.pixel(atX: x, y: 48)[0]
      let bottom = try image.pixel(atX: x, y: 78)[0]
      #expect(index == 0 ? top < 20 && bottom > 235 : top > 235 && bottom < 20)
    }
  }
}
