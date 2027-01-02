import SwiftData
import SwiftUI
import Testing
@testable import Joodle

extension DoodlePhotoTests {
  @Test func onlySavesFromThisJournalThatCanAffectPicturesRefreshTheIndex() throws {
    let store = try store()
    let context = ModelContext(store)
    let mood = DayMood(calendarDate: day, moodRawValue: "good", updatedAt: .now)
    let entry = DayEntry(body: "note", calendarDate: day)
    let photo = DoodlePhoto(photoID: kept.photoID, imageData: nil, createdAt: .now, role: "kept")
    func refresh(_ key: ModelContext.NotificationKey, _ ids: [PersistentIdentifier]) -> Bool {
      let save = Notification(name: ModelContext.didSave, object: context, userInfo: [key.rawValue: ids])
      return PhotoThumbnail.drawingsChanged(save, in: store)
    }
    #expect(!refresh(.insertedIdentifiers, [mood.persistentModelID]))
    #expect(!refresh(.updatedIdentifiers, [mood.persistentModelID]))
    #expect(!refresh(.deletedIdentifiers, [mood.persistentModelID]))
    #expect(refresh(.updatedIdentifiers, [entry.persistentModelID]))
    #expect(refresh(.deletedIdentifiers, [photo.persistentModelID]))
    #expect(refresh(.insertedIdentifiers, []))
    let other = Notification(name: ModelContext.didSave, object: ModelContext(try self.store()))
    #expect(!PhotoThumbnail.drawingsChanged(other, in: store))
  }

  @MainActor @Test func aSaveOfAJournalThatIsGoneDoesNotRefreshTheIndex() async throws {
    var refreshes = 0
    let changes = PhotoThumbnail.drawingChanges(in: try store()).sink { _ in refreshes += 1 }
    defer { changes.cancel() }
    do {
      let gone = try store()
      gone.mainContext.insert(DayEntry(body: "note", calendarDate: day))
      try gone.mainContext.save()
    }
    try await Task.sleep(for: .milliseconds(100))
    #expect(refreshes == 0)
  }

  @MainActor @Test func anOpenDayFollowsAPhotoSavedAndDeletedByAnotherContext() async throws {
    let store = try store()
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let bytes = try drawing(PhotoLink(photoID: kept.photoID, role: .kept))
    let writer = ModelContext(store)
    writer.insert(DayEntry(body: "", calendarDate: day, drawingData: bytes))
    try writer.save()
    let view = FinishedDoodle(drawing: bytes, side: 80, size: .card(240), color: .red, tint: .blue) {
      Color(.sRGB, red: 1, green: 0, blue: 0).frame(width: 80, height: 80)
    }
    .modifier(PhotoSourcesReader(cache: PhotoThumbnailCache(directory: folder)))
    .modelContainer(store)
    let host = try HostedView(view, size: CGSize(width: 80, height: 80))
    defer { host.close() }

    func waitForColor(red: Bool) async throws {
      for _ in 0..<50 {
        try await Task.sleep(for: .milliseconds(50))
        let image = try host.image()
        let pixel = try image.pixel(atX: 40, y: 20)
        let edge = try image.pixel(atX: 40, y: 1)
        if pixel[1] < 10 && (red ? pixel[0] > 240 && edge[0] > 240 : pixel[0] < 10) { return }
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

  @MainActor @Test func aPhotoHasABorderWithAOnePointGapOnlyInMoodViewOrWhileItMoves() async throws {
    let store = try store()
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let slot = try first(store, photo: PhotoLink(role: .kept))
    let data = try #require(slot.data)
    let gray = MoodDayStyle(day: day.displayDate, moodsByDate: [:])?.doodleColor
    let view = HStack(alignment: .top, spacing: 0) {
      ForEach([nil, gray, Mood.good.color], id: \.self) { tint in
        DoodleCarouselCell(
          entry: nil, doodles: [Doodle(drawingData: data)], displaySize: 44, dotStyle: .past,
          highlighted: false, scale: 1, tint: tint)
      }
      FinishedDoodle(drawing: data, side: 160, size: .card(480), color: .red, tint: Mood.good.color) { Color.red }
      DoodleCarouselCell(
        entry: nil, doodles: [Doodle(drawingData: data)], displaySize: 44, dotStyle: .past,
        highlighted: false, scale: 1, moving: true)
    }
    .modifier(PhotoSourcesReader(cache: PhotoThumbnailCache(directory: folder)))
    .modelContainer(store)
    let host = try HostedView(view, size: CGSize(width: 336, height: 160))
    defer { host.close() }
    try await Task.sleep(for: .seconds(1))
    let scale = host.window.traitCollection.displayScale
    let image = try host.image(scale: scale)
    func pixel(_ x: CGFloat, _ y: CGFloat) throws -> [UInt8] {
      try image.pixel(atX: Int(x * scale), y: Int(y * scale))
    }
    func sample(_ x: Int, _ y: Int) throws -> [UInt8] {
      try pixel(CGFloat(x) + 0.5, CGFloat(y) + 0.5)
    }
    let plain = try sample(22, 1)
    let plainCorner = try sample(3, 3)
    let unrated = try sample(66, 1)
    let dayCorner = try sample(136, 4)
    let calendarCorner = try sample(92, 2)
    #expect(plain[0] < 15)
    #expect(plainCorner[0] < 15)
    #expect(try pixel(1.75, 2.75)[0] > 200)
    #expect(try sample(143, 11)[0] < 15)
    #expect(unrated == [132, 136, 143, 255])
    #expect(dayCorner == [255, 255, 255, 255])
    #expect(calendarCorner == [30, 154, 120, 255])
    for start in [88, 292] {
      let corner = try pixel(CGFloat(start) + 4.5, 5.75)
      #expect(corner[0] < 120)
    }
    let movingGap = try sample(314, 2)
    #expect(movingGap == [255, 255, 255, 255])
    for (x, width) in [(110, 2), (212, 3)] {
      let border = try sample(x, width - 1)
      let gap = try sample(x, width)
      let photo = try sample(x, width + 1)
      #expect(border == [30, 154, 120, 255])
      #expect(gap == [255, 255, 255, 255])
      #expect(photo[0] < 15)
    }
  }
}

extension DoodlePhotoTests {
  @MainActor @Test func theLinesOnAPhotoHaveTheLightShadeOfTheThemeOrTheMoodInDarkMode() async throws {
    let store = try store()
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let data = try savedDrawing(.kept, color: [0, 0, 255], in: store)
    let entry = DayEntry(body: "", calendarDate: "2026-07-06", drawingData: data)
    store.mainContext.insert(entry)
    try store.mainContext.save()
    func day(mood: Mood?, isFuture: Bool) -> YearGridDotCell {
      let date: CalendarDate = "2026-07-06"
      return YearGridDotCell(
        dotStyle: .past, hasEntry: true, hasDrawing: true, entry: entry, entryID: nil, isHighlighted: false,
        isSelected: false, scale: 1, hasAnimated: true, animationDelay: 0, isInMoveMode: false,
        isAvailableForMove: false, isSourceDate: false, month: 7, daySide: 55, showsTodayLine: false,
        moodStyle: MoodDayStyle(
          date: date, today: isFuture ? "2026-07-01" : date, moodsByDate: mood.map { [date.dateString: $0] } ?? [:]))
    }
    func header(tint: Color?) -> DoodleCarouselCell {
      DoodleCarouselCell(
        entry: entry, doodles: entry.doodles, displaySize: 60, dotStyle: .past, highlighted: false, scale: 1, tint: tint)
    }
    let view = HStack(spacing: 0) {
      ForEach(Array([
        AnyView(header(tint: nil)), AnyView(header(tint: Mood.good.color)), AnyView(day(mood: .good, isFuture: false)),
        AnyView(day(mood: nil, isFuture: false)), AnyView(day(mood: nil, isFuture: true)),
      ].enumerated()), id: \.offset) { $0.element.frame(width: 60, height: 60) }
    }
    .modifier(PhotoSourcesReader(cache: PhotoThumbnailCache(directory: folder)))
    .modelContainer(store)
    .environment(\.colorScheme, .dark)
    let host = try HostedView(view, size: CGSize(width: 300, height: 60))
    defer { host.close() }
    try await Task.sleep(for: .seconds(1))
    let image = try host.image(scale: host.window.traitCollection.displayScale)
    let side = image.height
    let expected: [Color] = [
      .appDrawingColor(forMonth: 7), Mood.good.color, Mood.good.color, Mood.color(of: nil), Mood.color(of: nil),
    ]
    for (index, color) in expected.map(\.lightBytes).enumerated() {
      let shown = try #require(image.cropping(to: CGRect(x: index * side, y: 0, width: side, height: side)))
      #expect(try shown.pixelCount(of: color.map(Int.init)) > 20, "day \(index) has no \(color)")
    }
  }

  @MainActor @Test func theDayDrawsTheLinesOnAPhotoInTheColorOfItsMood() async throws {
    let store = try store()
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let entry = DayEntry(
      body: "", calendarDate: "2026-07-06", drawingData: try savedDrawing(.kept, color: [0, 0, 255], in: store))
    store.mainContext.insert(entry)
    try store.mainContext.save()
    let date: CalendarDate = "2026-07-06"
    let view = EntryEditingView(
      date: entry.displayDate, entry: entry,
      moodStyle: MoodDayStyle(date: date, today: date, moodsByDate: [date.dateString: .good]))
      .modifier(PhotoSourcesReader(cache: PhotoThumbnailCache(directory: folder)))
      .modelContainer(store)
      // The border has the dark shade, so the light one is only in the lines.
      .environment(\.colorScheme, .dark)
    let host = try HostedView(view, size: CGSize(width: 390, height: 460))
    defer { host.close() }
    try await Task.sleep(for: .seconds(1))
    #expect(try host.image().pixelCount(of: Mood.good.color.lightBytes.map(Int.init)) > 200)
  }
}

private final class ScrubbedDay: ObservableObject {
  @Published var index = 0
}

extension DoodlePhotoTests {
  private enum Shown {
    case photo, both, lines
  }

  @MainActor @Test(arguments: [false, true])
  func aCalendarDayFadesBetweenItsPhotoAndItsLines(raised: Bool) async throws {
    let store = try store()
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let link = PhotoLink(role: .kept)
    let bytes = try drawing(link)
    let entry = DayEntry(body: "", calendarDate: day, drawingData: bytes)
    let lines = try JSONEncoder().encode([line])
    #expect(entry.appendDoodle(drawingData: lines, thumbnail20: nil, thumbnail200: nil))
    let context = ModelContext(store)
    let jpeg = try DoodlePhotoJPEG(square: square(120)).data
    context.insert(DoodlePhoto(photoID: link.photoID, imageData: jpeg, createdAt: .now, role: "kept"))
    context.insert(entry)
    try context.save()
    let names = try await PhotoThumbnailCache(directory: folder)
      .prepare(in: store, pixels: Int(DrawingThumbnailCache.maxSide))
    let saved = try #require(PhotoThumbnail(bytes, sources: names, size: .calendar))
    // The calendar has to make an unreadable picture again.
    try Data([1]).write(to: folder.appending(path: saved.name))

    let item = DateItem(id: entry.dateString, date: entry.displayDate)
    let view = YearGridView(
      year: 2026, dotsSpacing: 46, horizontalPadding: 40, items: [item], entries: [entry],
      highlightedItemId: nil, selectedItemId: raised ? item.id : nil, isInMoveMode: false,
      moveSourceDateString: nil
    )
    .padding(.top, 60)
    .modifier(PhotoSourcesReader(cache: PhotoThumbnailCache(directory: folder)))
    .modelContainer(store)
    let host = try HostedView(view, size: CGSize(width: 402, height: 130))
    defer { host.close() }
    let column = CalendarGridHelper.leadingEmptySlots(for: 2026, startOfWeek: UserPreferences.shared.startOfWeek)
    try await Task.sleep(for: .seconds(1.4))

    var shown: [Shown] = []
    let clock = ContinuousClock()
    let deadline = clock.now + .seconds(20)
    let fades: [[Shown]] = [[.photo, .both, .lines], [.lines, .both, .photo]]
    while clock.now < deadline, !fades.allSatisfy(shown.contains) {
      // The photo is black here, the lines leave it white.
      let level = try host.image().pixel(atX: 43 + column * 52, y: 48)[0]
      let current: Shown = level < 20 ? .photo : level > 235 ? .lines : .both
      if shown.last != current { shown.append(current) }
      try await Task.sleep(for: .milliseconds(15))
    }
    for fade in fades { #expect(shown.contains(fade), "The day showed \(shown)") }
  }
}

private struct ScrubHeader: View {
  let entries: [DayEntry]
  @ObservedObject var day: ScrubbedDay

  var body: some View {
    GeometryReader { geometry in
      HeaderView(
        highlightedEntry: entries[day.index], geometry: geometry, highlightedItem: nil,
        selectedYear: .constant(2026), onSettingsAction: {}, onShareAction: {}, showsButtons: false
      )
    }
  }
}

extension DoodlePhotoTests {
  @MainActor @Test func scrubbingToTheSameDrawingOnAnotherDateKeepsItAtFullSize() async throws {
    let bytes = try JSONEncoder().encode([line])
    let first = DayEntry(body: "", calendarDate: day, drawingData: bytes)
    let next = DayEntry(body: "", calendarDate: "2026-12-23", drawingData: bytes)
    let thumbnail = UIImage(cgImage: try square(64)).pngData()
    first.drawingThumbnail200 = thumbnail
    next.drawingThumbnail200 = thumbnail
    let shown = ScrubbedDay()
    let host = try HostedView(ScrubHeader(entries: [first, next], day: shown), size: CGSize(width: 220, height: 100))
    defer { host.close() }
    try await Task.sleep(for: .seconds(1))
    let settled = try #require(try host.image().dataProvider?.data)
    shown.index = 1
    try await Task.sleep(for: .milliseconds(50))
    let moving = try #require(try host.image().dataProvider?.data)
    #expect(CFEqual(settled, moving))
  }
}

private final class SavedPicture {
  var show: ShowSavedPicture?
  var lineAppearances = 0
}

private struct SavedDay: View {
  @Environment(\.showSavedPicture) private var showSavedPicture
  @Query private var entries: [DayEntry]
  let picture: SavedPicture

  var body: some View {
    HStack(spacing: 0) {
      if let data = entries.first?.drawingData {
        FinishedDoodle(drawing: data, side: 160, size: .card(480), color: .red) { fallback }
        FinishedDoodle(drawing: data, side: 44, size: .calendar, color: .red) { fallback }
      }
    }
    .frame(width: 204, height: 160)
    .onAppear { picture.show = showSavedPicture }
  }

  private var fallback: some View {
    Color.red.onAppear { picture.lineAppearances += 1 }
  }
}

extension DoodlePhotoTests {
  @MainActor @Test func savingShowsThePictureBeforeEitherViewCanShowTheLinesAlone() async throws {
    let store = try store()
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let picture = SavedPicture()
    let view = SavedDay(picture: picture)
      .modifier(PhotoSourcesReader(cache: PhotoThumbnailCache(directory: folder)))
      .modelContainer(store)
    let host = try HostedView(view, size: CGSize(width: 204, height: 160))
    defer { host.close() }
    try await Task.sleep(for: .milliseconds(150))
    let show = try #require(picture.show)
    let slot = try first(store, photo: PhotoLink(role: .kept))
    show(slot.data)
    for _ in 0..<60 {
      try await Task.sleep(for: .milliseconds(30))
      let image = try host.image()
      if try image.pixel(atX: 80, y: 40)[0] < 15, try image.pixel(atX: 182, y: 69)[0] < 15 {
        #expect(picture.lineAppearances == 0)
        return
      }
    }
    Issue.record("The day and calendar did not show the saved picture")
  }
}

private struct SavingView: View {
  @Environment(\.showSavedPicture) private var showSavedPicture
  let updated: (ShowSavedPicture) -> Void

  var body: some View {
    updated(showSavedPicture)
    return Color.clear
  }
}

extension DoodlePhotoTests {
  @MainActor @Test func aViewThatSavesIsNotUpdatedWhenThePicturesChange() async throws {
    let store = try store()
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    var updates = 0
    let drawings = try (0..<4).map { _ in
      let link = PhotoLink(role: .kept)
      return (photoID: link.photoID, data: try drawing(link))
    }
    var displayed = Set<Int>()
    var save: ShowSavedPicture?
    let view = SavingView {
      save = $0
      updates += 1
    }
    .overlay {
      ForEach(drawings.indices, id: \.self) { index in
        DoodlePictureReader(drawing: drawings[index].data, size: .calendar) { picture in
          if case .photo = picture { Color.clear.onAppear { displayed.insert(index) } }
        }
      }
    }
    .modifier(PhotoSourcesReader(cache: PhotoThumbnailCache(directory: folder)))
    .modelContainer(store)
    let host = try HostedView(view, size: CGSize(width: 40, height: 40))
    defer { host.close() }

    for _ in 0..<100 where save == nil { try await Task.sleep(for: .milliseconds(30)) }
    let show = try #require(save)
    let writer = ModelContext(store)
    let entry = DayEntry(body: "", calendarDate: day)
    writer.insert(entry)
    let jpeg = try DoodlePhotoJPEG(square: square(12)).data
    func showDrawing(at index: Int) async throws {
      entry.drawingData = drawings[index].data
      writer.insert(DoodlePhoto(photoID: drawings[index].photoID, imageData: jpeg, createdAt: .now, role: "kept"))
      try writer.save()
      show(drawings[index].data)
      for _ in 0..<100 where !displayed.contains(index) { try await Task.sleep(for: .milliseconds(30)) }
      try #require(displayed.contains(index))
    }

    try await showDrawing(at: 0)
    // A late layout can update the saving view independently of the picture.
    for index in drawings.indices.dropFirst() {
      let before = updates
      try await showDrawing(at: index)
      if updates == before { return }
    }
    Issue.record("The saving view updated on every picture change")
  }
}
