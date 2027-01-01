import SwiftData
import SwiftUI
import Testing
@testable import Joodle

private final class OpenDay: ObservableObject {
  @Published var entry: DayEntry
  var displayedDoodle = 0

  init(_ entry: DayEntry) { self.entry = entry }
}

private struct OpenDayView: View {
  @ObservedObject var day: OpenDay

  var body: some View {
    EntryEditingView(
      date: day.entry.displayDate, entry: day.entry, onDisplayedDoodleChange: { day.displayedDoodle = $0 })
  }
}

extension DoodlePhotoTests {
  private static let red = [255, 0, 0]
  private static let blue = [0, 0, 255]
  /// A line through the middle of the card, from top to bottom.
  private static let middle = PathData(points: [CGPoint(x: 170, y: 10), CGPoint(x: 170, y: 330)])

  /// Show the first day.
  @MainActor private func show(
    _ entries: [DayEntry], in store: ModelContainer, folder: URL
  ) throws -> (day: OpenDay, host: HostedView) {
    for entry in entries { store.mainContext.insert(entry) }
    try store.mainContext.save()
    let day = OpenDay(entries[0])
    let view = OpenDayView(day: day)
      .modifier(PhotoSourcesReader(cache: PhotoThumbnailCache(directory: folder)))
      .modelContainer(store)
    return (day, try HostedView(view, size: CGSize(width: 390, height: 460)))
  }

  private func entry(_ date: String, _ drawing: Data) -> DayEntry {
    DayEntry(body: "", calendarDate: CalendarDate(stringLiteral: date), drawingData: drawing)
  }

  /// Return the color in the middle of the card.
  @MainActor private func card(_ host: HostedView) throws -> [Int] {
    try host.image().pixel(atX: Int(host.window.bounds.midX), y: 190).prefix(3).map(Int.init)
  }

  private func near(_ a: [Int], _ b: [Int]) -> Bool { zip(a, b).allSatisfy { abs($0 - $1) < 12 } }

  @MainActor private func waitForCard(_ color: [Int], in host: HostedView) async throws {
    for _ in 0..<100 {
      if near(try card(host), color) { return }
      try await Task.sleep(for: .milliseconds(30))
    }
    Issue.record("The card shows \(try card(host)), not \(color)")
  }

  /// Wait until the line through the middle is drawn and return its color.
  @MainActor private func waitForLine(in host: HostedView) async throws -> [Int] {
    for _ in 0..<100 {
      let color = try card(host)
      if color[0] - color[2] > 150 {
        try await Task.sleep(for: .milliseconds(300))
        return try card(host)
      }
      try await Task.sleep(for: .milliseconds(30))
    }
    throw CocoaError(.featureUnsupported)
  }

  /// Return a date whose day of two doodles opens on the second one for the next two seconds.
  private func dateOnSecondDoodle() async throws -> String {
    let dates = (1...30).map { String(format: "2026-07-%02d", $0) }
    for _ in 0..<100 {
      let date = dates.first { date in
        [Date.now, .now + 2].allSatisfy { DoodleCarouselCell.displayedIndex(count: 2, seed: date, at: $0) == 1 }
      }
      if let date { return date }
      try await Task.sleep(for: .milliseconds(100))
    }
    throw CocoaError(.featureUnsupported)
  }

  @MainActor private func pagers(in view: UIView) -> [UICollectionView] {
    (view as? UICollectionView).map { [$0] } ?? view.subviews.flatMap { pagers(in: $0) }
  }

  @MainActor private func pager(in view: UIView) -> UICollectionView? { pagers(in: view).first }

  /// Return the animations that change the opacity of the layer or of a layer in it.
  private func fades(in layer: CALayer) -> [CAAnimation] {
    (layer.animationKeys() ?? []).filter { $0.contains("opacity") }.compactMap(layer.animation(forKey:))
      + (layer.sublayers ?? []).flatMap { fades(in: $0) }
  }

  /// End a swipe to the second page.
  @MainActor private func swipeToNextPage(_ pager: UICollectionView) {
    let next = CGPoint(x: pager.bounds.width, y: 0)
    var target = next
    pager.delegate?.scrollViewWillBeginDragging?(pager)
    pager.contentOffset = next
    pager.delegate?.scrollViewWillEndDragging?(pager, withVelocity: .zero, targetContentOffset: &target)
    pager.delegate?.scrollViewDidEndDragging?(pager, willDecelerate: false)
    pager.delegate?.scrollViewDidEndDecelerating?(pager)
  }

  @MainActor @Test func aPhotoDayStaysOnItsDoodleWhileTheNextDayFadesIn() async throws {
    let store = try store()
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let (red, blue) = (try savedDrawing(.kept, color: Self.red, in: store), try savedDrawing(.kept, color: Self.blue, in: store))
    let lines = entry("2026-07-31", try JSONEncoder().encode([line]))
    let photos = entry(try await dateOnSecondDoodle(), red)
    #expect(photos.appendDoodle(drawingData: blue, thumbnail20: nil, thumbnail200: nil))
    let (day, host) = try show([lines, photos], in: store, folder: folder)
    defer { host.close() }
    day.entry = photos
    try await waitForCard(Self.blue, in: host)
    day.entry = lines
    let first = try card(host)
    #expect(first[2] > 200 && first[0] < 60, "The first frame shows \(first)")
  }

  @MainActor @Test func linesStayWhileAPhotoFadesIn() async throws {
    let store = try store()
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let lines = entry("2026-07-06", try JSONEncoder().encode([Self.middle]))
    let photo = entry("2026-07-07", try savedDrawing(.kept, color: Self.blue, in: store))
    let (day, host) = try show([lines, photo], in: store, folder: folder)
    defer { host.close() }
    let drawn = try await waitForLine(in: host)
    day.entry = photo
    let first = try card(host)
    #expect(first[0] - first[2] > 100, "The first frame shows \(first), the line was \(drawn)")
    try await waitForCard(Self.blue, in: host)
  }

  @MainActor @Test(arguments: [nil, PhotoLink.Role.traced])
  func linesDoNotStayUnderAnotherDayOfLines(role: PhotoLink.Role?) async throws {
    let store = try store()
    let drawing = try role.map { try self.drawing(PhotoLink(role: $0), lines: [Self.middle]) }
      ?? JSONEncoder().encode([Self.middle])
    let entries = [entry("2026-07-06", drawing), entry("2026-07-07", try JSONEncoder().encode([line]))]
    let (day, host) = try show(entries, in: store, folder: .temporaryDirectory)
    defer { host.close() }
    _ = try await waitForLine(in: host)
    day.entry = entries[1]
    let first = try card(host)
    #expect(first[0] - first[2] < 50, "The first frame shows \(first)")
  }

  @MainActor @Test func theCardDoesNotGetPalerBetweenTwoPhotos() async throws {
    let store = try store()
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    // The second day shows its photo before the fade, so its cached picture is there at once.
    let entries = try ["2026-07-06", "2026-07-07"].map { entry($0, try savedDrawing(.kept, color: Self.red, in: store)) }
    let (day, host) = try show(entries, in: store, folder: folder)
    defer { host.close() }
    for entry in [entries[0], entries[1], entries[0]] {
      day.entry = entry
      try await Task.sleep(for: .milliseconds(300))
      try await waitForCard(Self.red, in: host)
    }
    day.entry = entries[1]
    for _ in 0..<25 {
      let color = try card(host)
      #expect(near(color, Self.red), "The card shows \(color)")
      try await Task.sleep(for: .milliseconds(10))
    }
  }

  @MainActor @Test func theNewPhotoStandsAtFullStrengthBelowTheOldOne() async throws {
    let store = try store()
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let entries = try [("2026-07-06", Self.red), ("2026-07-07", Self.blue)].map {
      entry($0, try savedDrawing(.kept, color: $1, in: store))
    }
    let (day, host) = try show(entries, in: store, folder: folder)
    defer { host.close() }
    try await waitForCard(Self.red, in: host)
    let old = try #require(pager(in: host.window))
    day.entry = entries[1]
    _ = try host.image()
    let new = try #require(pagers(in: host.window).first { $0 !== old })
    #expect(!new.visibleCells.isEmpty)
    #expect(fades(in: new.layer).isEmpty)
  }

  @MainActor @Test func aCardThatFadesOutTakesNoTaps() async throws {
    let store = try store()
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let entries = try [("2026-07-06", Self.red), ("2026-07-07", Self.blue)].map {
      entry($0, try savedDrawing(.kept, color: $1, in: store))
    }
    let (day, host) = try show(entries, in: store, folder: folder)
    defer { host.close() }
    try await waitForCard(Self.red, in: host)
    let old = try #require(pager(in: host.window))
    let middle = CGPoint(x: 200, y: 190)
    #expect(host.window.hitTest(middle, with: nil)?.isDescendant(of: old) == true)
    day.entry = entries[1]
    _ = try host.image()
    #expect(old.window != nil)
    #expect(host.window.hitTest(middle, with: nil)?.isDescendant(of: old) == false)
  }

  @MainActor @Test func aSwipeReportsTheNextDoodle() async throws {
    let store = try store()
    let single = entry("2026-07-06", try JSONEncoder().encode([line]))
    let (day, host) = try show([single], in: store, folder: .temporaryDirectory)
    defer { host.close() }
    _ = try host.image()
    let pager = try #require(pager(in: host.window))
    swipeToNextPage(pager)
    for _ in 0..<50 where day.displayedDoodle != 1 { try await Task.sleep(for: .milliseconds(30)) }
    #expect(day.displayedDoodle == 1)
  }

  @MainActor @Test func aSwipeThatEndsAfterTheDayChangedDoesNotTurnThePage() async throws {
    let store = try store()
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let entries = try [("2026-07-06", Self.red), ("2026-07-07", Self.blue)].map {
      entry($0, try savedDrawing(.kept, color: $1, in: store))
    }
    let (day, host) = try show(entries, in: store, folder: folder)
    defer { host.close() }
    try await waitForCard(Self.red, in: host)
    let old = try #require(pager(in: host.window))
    day.entry = entries[1]
    _ = try host.image()
    #expect(old.window != nil)
    swipeToNextPage(old)
    try await waitForCard(Self.blue, in: host)
    #expect(day.displayedDoodle == 0)
  }
}
