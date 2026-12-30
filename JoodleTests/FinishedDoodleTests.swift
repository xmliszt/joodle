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
