import SwiftData
import SwiftUI
import Testing
@testable import Joodle

extension DoodlePhotoTests {
  @Test func onlyTheLastTwoWeekAndMonthPagesPrepareFilm() {
    let eager = ShareCardStyle.allCases.filter(PhotoRollPage.prepare(for:))
    #expect(Set(eager) == [.weekMoodFaces, .monthMoodFaces, .weekPhotoRoll, .monthPhotoRoll])
    for scope in [ShareCardScope.day, .year] {
      #expect(PhotoRollPage.period(scope: scope, year: 2026, month: 12, weekStart: day.displayDate) == nil)
    }
  }

  @Test func voiceOverReadsTheDisplayedMonthAndBothYearsOfANewYearWeek() {
    func spoken(_ period: PhotoRoll) -> String {
      let request = PhotoRollPage.Request(period: period, importedAt: nil, prepare: true,
        locale: Locale(identifier: "ja_JP"), theme: .orange, scheme: .light, watermark: true)
      return PhotoRollPage(request: request, frames: [], image: nil, pictures: []).accessibilityValue
    }
    #expect(spoken(.month(year: 2026, month: 12)) == "2026年12月")
    let start = CalendarDate(year: 2026, month: 12, day: 29).displayDate
    let week = spoken(.week(year: 2026, start: start))
    let dates = week.split { !$0.isNumber }.compactMap { Int($0) }
    #expect(dates == [2026, 12, 29, 2027, 1, 4])
  }

  @MainActor @Test func changingColorOrReturningToMoodFacesReusesThePicturesUntilAnImport() async throws {
    let store = try store()
    let drawing = try savedDrawing(.kept, color: [0, 0, 255], in: store)
    let context = ModelContext(store)
    context.insert(DayEntry(body: "", calendarDate: day, drawingData: drawing))
    try context.save()
    func request(_ scheme: ColorScheme, prepare: Bool = true, sync: Date? = nil) -> PhotoRollPage.Request {
      .init(period: .month(year: 2026, month: 12), importedAt: sync, prepare: prepare,
            locale: .current, theme: .orange, scheme: scheme, watermark: false)
    }
    var light: PhotoRollPage?
    await PhotoRollPage.update(request(.light), after: nil, in: store) { light = $0 }
    let original = try #require(light?.pictures.first?.image)
    try context.delete(model: DoodlePhoto.self)
    try context.save()
    let dark = try await PhotoRollPage.load(request(.dark), after: light, in: store)
    #expect(dark?.pictures.first?.image?.photo === original.photo)
    #expect(dark?.image != nil && dark?.image !== light?.image)
    let grid = try await PhotoRollPage.load(request(.dark, prepare: false), after: dark, in: store)
    let faces = try await PhotoRollPage.load(request(.dark), after: grid, in: store)
    #expect(faces?.pictures.first?.image?.lines === original.lines)
    let refreshed = try await PhotoRollPage.load(request(.dark, sync: .now), after: faces, in: store)
    #expect(refreshed == nil)
  }

  @MainActor @Test func aCancelledRequestCannotClearTheNewerPage() async throws {
    let store = try store()
    let request = PhotoRollPage.Request(period: .month(year: 2026, month: 12), importedAt: nil,
                                        prepare: true, locale: .current, theme: .orange, scheme: .light, watermark: false)
    await Task { @MainActor in
      withUnsafeCurrentTask { $0?.cancel() }
      await PhotoRollPage.update(request, after: nil, in: store) { _ in
        Issue.record("Cancelled request replaced the visible page")
      }
    }.value
  }

  @MainActor @Test func unreadableDataCannotLeaveABlankPage() async throws {
    let store = try store()
    let context = ModelContext(store)
    context.insert(DayEntry(body: "", calendarDate: day, drawingData: try drawing(kept)))
    context.insert(DoodlePhoto(photoID: kept.photoID, imageData: Data([1]), createdAt: .now, role: "kept"))
    try context.save()
    let request = PhotoRollPage.Request(period: .month(year: 2026, month: 12), importedAt: nil,
                                        prepare: true, locale: .current, theme: .orange, scheme: .dark, watermark: false)
    let result = try await PhotoRollPage.load(request, after: nil, in: store)
    #expect(result == nil)
  }

  @MainActor @Test(arguments: [ShareCardScope.month, .week])
  func aSyncedPhotoAddsTheLastPageWithoutMovingTheSelection(scope: ShareCardScope) async throws {
    let store = try store()
    let context = ModelContext(store)
    let entry = DayEntry(body: "", calendarDate: day, drawingData: try JSONEncoder().encode([line]))
    entry.appendDoodle(drawingData: try drawing(kept), thumbnail20: nil, thumbnail200: nil)
    context.insert(entry)
    try context.save()
    let period = try #require(PhotoRollPage.period(scope: scope, year: 2026, month: 12, weekStart: day.displayDate))
    let style: ShareCardStyle = scope == .month ? .monthPhotoRoll : .weekPhotoRoll
    func request(_ period: PhotoRoll, prepare: Bool = true, sync: Date? = nil) -> PhotoRollPage.Request {
      .init(period: period, importedAt: sync, prepare: prepare, locale: .current,
            theme: .rainbow, scheme: .light, watermark: true)
    }
    let missing = try await PhotoRollPage.load(request(period, prepare: false), after: nil, in: store)
    #expect(PhotoRollPage.styles(scope: scope, page: missing) == scope.gridStyles)
    context.insert(DoodlePhoto(photoID: kept.photoID, imageData: try DoodlePhotoJPEG(square: square(10)).data,
                               createdAt: .now, role: "kept"))
    try context.save()
    let sync = Date()
    let arrived = try await PhotoRollPage.load(request(period, prepare: false, sync: sync), after: missing, in: store)
    #expect(PhotoRollPage.styles(scope: scope, page: arrived) == scope.gridStyles + [style])
    #expect(PhotoRollPage.styles(scope: .year, page: arrived) == ShareCardScope.year.gridStyles)
    #expect(PhotoRollPage.selection(scope.pictureStyle, scope: scope, page: arrived) == scope.pictureStyle)
    #expect(arrived?.image == nil)
    let waiting = try #require(arrived)
    let drawing = try #require(waiting.frames.first?.drawing)
    #expect(waiting.placeholder(selected: false, grid: [:]) == nil)
    let placeholder = try #require(waiting.placeholder(selected: true, grid: [:])?.first)
    #expect(placeholder.image == nil)
    let grid = await ShareCardPicture.load([drawing], for: scope.pictureStyle, in: store)
    #expect(waiting.placeholder(selected: true, grid: grid)?.first?.image != nil)
    let current = request(period, sync: sync)
    let loaded = try await PhotoRollPage.load(current, after: arrived, in: store)
    let page = try #require(loaded)
    #expect(PhotoRollPage.selection(style, scope: scope, page: page) == style)
    #expect(page.displayedImage(for: current) === page.image)
    #expect(style.photoEntries(day: nil, week: [entry], month: [entry]).isEmpty)
    #expect(page.image?.size.height == style.cardSize.height + 120)
    #expect(page.displayedImage(for: request(period)) == nil)
    var shared: [UIImage] = []
    let faces: ShareCardStyle = scope == .month ? .monthMoodFaces : .weekMoodFaces
    page.share(selected: faces, current: current) { shared.append($0) }
    page.share(selected: style, current: request(period)) { shared.append($0) }
    page.share(selected: style, current: current) { shared.append($0) }
    #expect(shared.count == 1 && shared.first === page.image)
    #expect(!style.forcesWiggle && !style.isAnimatedStyle)
    #expect(style.isMonthStyle == (scope == .month))
    #expect(style.isWeekStyle == (scope == .week))

    let other = request(.month(year: 2026, month: 11), sync: sync)
    let empty = try await PhotoRollPage.load(other, after: page, in: store)
    #expect(PhotoRollPage.styles(scope: scope, page: empty) == scope.gridStyles)
    #expect(PhotoRollPage.selection(style, scope: scope, page: empty) == scope.gridStyles.last)
    #expect(PhotoRollPage.selection(scope.pictureStyle, scope: scope, page: empty) == scope.pictureStyle)

    context.delete(entry)
    try context.save()
    let removed = try await PhotoRollPage.load(request(period), after: page, in: store)
    #expect(removed == nil)
  }
}

private struct DestinationStyle: PrimitiveButtonStyle {
  @Environment(\.isEnabled) private var enabled
  let report: (Bool) -> Void

  init(report: @escaping (Bool) -> Void) { self.report = report }

  func makeBody(configuration: Configuration) -> some View {
    configuration.label.onAppear { report(enabled) }
  }
}

extension DoodlePhotoTests {
  @MainActor @Test(arguments: [true, false])
  func bothDestinationsWaitForTheDisplayedRoll(waiting: Bool) async throws {
    let sheet = ShareCardSelectorView(year: 2026)
    var share: Bool?
    var instagram: Bool?
    let buttons = HStack {
      sheet.shareButton(waitingForRoll: waiting, action: {}).buttonStyle(DestinationStyle { share = $0 })
      sheet.instagramShareButton(waitingForRoll: waiting, action: {}).buttonStyle(DestinationStyle { instagram = $0 })
    }
    let host = try HostedView(buttons, size: CGSize(width: 402, height: 200))
    defer { host.close() }
    for _ in 0..<50 where share == nil || instagram == nil {
      try await Task.sleep(for: .milliseconds(20))
    }
    #expect(share == !waiting)
    #expect(instagram == !waiting)
  }
}
