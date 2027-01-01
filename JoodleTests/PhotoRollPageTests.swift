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
    let current = request(period, sync: sync)
    let loaded = try await PhotoRollPage.load(current, after: arrived, in: store)
    let page = try #require(loaded)
    #expect(PhotoRollPage.selection(style, scope: scope, page: page) == style)
    #expect(page.displayedImage(for: current) === page.image)
    #expect(page.image?.size.height == style.cardSize.height + 120)
    #expect(page.displayedImage(for: request(period)) == nil)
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
