//
//  ShareCardPhotoTests.swift
//  JoodleTests
//

import AVFoundation
import SwiftData
import SwiftUI
import Testing

@testable import Joodle

/// Pure blue and pure red are on no card and in no line.
private let blue: [Int] = [0, 0, 255]
private let red: [Int] = [255, 0, 0]

extension DoodlePhotoTests {
  // MARK: - Which drawings have a picture

  @Test(arguments: [.minimal, .animatedMinimalVideo] as [ShareCardStyle])
  func onlyAKeptPhotoOnTheDeviceMakesAPicture(style: ShareCardStyle) async throws {
    let store = try store()
    let here = try savedDrawing(.kept, color: blue, in: store)
    let missing = try savedDrawing(.kept, color: nil, in: store)
    let traced = try savedDrawing(.traced, color: red, in: store)
    let pictures = await ShareCardPicture.load([here, missing, traced], for: style, in: store)
    #expect(Set(pictures.keys) == [here])
  }

  @Test func aCancelledLoadRendersNothing() async throws {
    let store = try store()
    let drawing = try savedDrawing(.kept, color: blue, in: store)
    let pictures = await Task {
      withUnsafeCurrentTask { $0?.cancel() }
      return await ShareCardPicture.load([drawing], for: .minimal, in: store)
    }.value
    #expect(pictures.isEmpty)
  }

  @Test(arguments: [
    (.minimal, "day"), (.weekGrid, "week"), (.monthGrid, "month"), (.weekMoodDoodles, "week"),
    (.dayMoodFace, ""), (.weekMoodFaces, ""), (.monthMoodFaces, ""), (.yearGridJoodles, ""),
  ] as [(ShareCardStyle, String)])
  func aCardLoadsThePhotosOfTheDaysItShows(style: ShareCardStyle, expected: String) {
    #expect(photoDays(of: style) == expected)
  }

  @Test(arguments: [(.day, "day"), (.week, "week"), (.month, "month"), (.year, "")] as [(ShareCardScope, String)])
  func aScopeLoadsThePhotosOfItsPreviews(scope: ShareCardScope, expected: String) {
    #expect(photoDays(of: scope.pictureStyle) == expected)
  }

  private func photoDays(of style: ShareCardStyle) -> String {
    let entries = ["day", "week", "month"].map { DayEntry(body: $0, calendarDate: day, drawingData: nil) }
    return style.photoEntries(day: entries[0], week: [entries[1]], month: [entries[2]]).map(\.body).joined()
  }

  // MARK: - Cards

  private static let photoStyles: [ShareCardStyle] = [
    .minimal, .excerpt, .detailed, .anniversary, .dayMoodDoodle, .weekGrid, .monthGrid, .monthMoodDoodles,
  ]

  @MainActor @Test(arguments: photoStyles)
  func aCardShowsAKeptPhoto(style: ShareCardStyle) async throws {
    let store = try store()
    let image = try await card(style, drawing: savedDrawing(.kept, color: blue, in: store), in: store)
    #expect(try image.pixelCount(of: blue) > 5_000)
  }

  @MainActor @Test(arguments: photoStyles, [.kept, .traced] as [PhotoLink.Role])
  func aCardShowsTheLinesAloneWhenAKeptPhotoIsMissingOrThePhotoIsTraced(
    style: ShareCardStyle, role: PhotoLink.Role
  ) async throws {
    let store = try store()
    let drawing = try savedDrawing(role, color: role == .traced ? red : nil, in: store)
    let image = try await card(style, drawing: drawing, in: store)
    let plain = try await card(style, drawing: savedDrawing(nil, color: nil, in: store), in: store)
    #expect(try difference(image, plain) < 0.01)
  }

  @MainActor @Test func aDayCardShowsTheOpenDoodleAndAWeekTheFirst() async throws {
    let store = try store()
    let entry = DayEntry(body: "", calendarDate: day, drawingData: try savedDrawing(.kept, color: red, in: store))
    entry.appendDoodle(
      drawingData: try savedDrawing(.kept, color: blue, in: store), thumbnail20: nil, thumbnail200: nil)
    let anniversary = try await card(.anniversary, entry: entry.entryForSharingDoodle(at: 1), in: store)
    #expect(try anniversary.pixelCount(of: blue) > 5_000)
    #expect(try anniversary.pixelCount(of: red) == 0)
    let week = try await card(.weekGrid, entry: entry, in: store)
    #expect(try week.pixelCount(of: red) > 5_000)
    #expect(try week.pixelCount(of: blue) == 0)
  }

  // MARK: - Mood border

  // The left edge of the photo's square in the file and the border's width on that card,
  // then the mood and the color of its border.
  @MainActor @Test(
    arguments: [(.dayMoodDoodle, 200, 13.6), (.weekMoodDoodles, 140, 6.8), (.monthMoodDoodles, 120, 6.8)] as [(ShareCardStyle, Int, Double)],
    [(.good, .light, [0x1E, 0x9A, 0x78]), (nil, .light, [0x84, 0x88, 0x8F]), (.good, .dark, [0x61, 0xEB, 0xCA])] as [(Mood?, ColorScheme, [Int])])
  func aMoodCardPutsABorderAndAGapAroundThePhoto(
    place: (style: ShareCardStyle, x: Int, width: Double), look: (mood: Mood?, scheme: ColorScheme, border: [Int])
  ) async throws {
    let store = try store()
    let image = try await card(
      place.style, drawing: savedDrawing(.kept, color: blue, in: store), mood: look.mood, on: "2026-03-09",
      in: store, colorScheme: look.scheme)
    let edge = try (0..<image.height).filter { try near(look.border, image.pixel(atX: place.x + 3, y: $0)) }
    let y = try #require(edge.isEmpty ? nil : edge[edge.count / 2])
    // Stay one pixel clear of the antialiased edge against the gap.
    #expect(try near(look.border, image.pixel(atX: place.x + Int(place.width) - 2, y: y)))
    #expect(try near(look.scheme == .dark ? [0, 0, 0] : [255, 255, 255], image.pixel(atX: place.x + Int(place.width) + 2, y: y)))
    #expect(try near(blue, image.pixel(atX: place.x + Int(place.width) + 6, y: y)))
  }

  @MainActor @Test func aDarkCardDrawsTheLinesInTheLightShadeOfTheThemeOrTheMood() async throws {
    let store = try store()
    let drawing = try savedDrawing(.kept, color: blue, in: store)
    let plain = try await card(.minimal, drawing: drawing, mood: nil, in: store, colorScheme: .dark)
    #expect(try plain.pixelCount(of: theme) > 1_000)
    let mood = try await card(.dayMoodDoodle, drawing: drawing, mood: .good, in: store, colorScheme: .dark)
    #expect(try mood.pixelCount(of: [0x1E, 0x9A, 0x78]) > 1_000)
  }

  @Test(arguments: [(.minimal, false), (.weekGrid, true), (.monthMoodDoodles, true)] as [(ShareCardStyle, Bool)])
  func onlyTheSmallCellsHaveTheThickLinesOfTheCalendar(style: ShareCardStyle, thick: Bool) async throws {
    let store = try store()
    let drawing = try savedDrawing(.kept, color: blue, in: store)
    let pictures = await ShareCardPicture.load([drawing], for: style, in: store)
    guard case .finished(let picture) = pictures[drawing] else { throw CocoaError(.featureUnsupported) }
    let alpha = try #require(picture.lines.dataProvider?.data) as Data
    let unit = Double(picture.lines.width) / 342
    // Four units below the middle of a line, which reaches 2.5 units or 4.5 units.
    let row = Int(304 * unit), column = Int(170 * unit)
    #expect((alpha[picture.lines.bytesPerRow * row + column] > 0) == thick)
  }

  @MainActor @Test func aCardWithoutMoodsHasNoBorder() async throws {
    let store = try store()
    let image = try await card(.weekGrid, drawing: savedDrawing(.kept, color: blue, in: store), on: "2026-03-09", in: store)
    #expect(try (0..<image.height).contains { try near(blue, image.pixel(atX: 141, y: $0)) })
  }

  // MARK: - Preview

  @Test func aKeptPhotoWaitsForTheCurrentPreview() throws {
    let data = try drawing(kept)
    let current = ShareCardPreview.Request(drawings: [data], style: .minimal, importedAt: .now)
    let other = try drawing(PhotoLink(role: .kept))
    let pending: [ShareCardPreview.Request?] = [
      nil,
      .init(drawings: [other], style: .minimal, importedAt: current.importedAt),
      .init(drawings: [data], style: .animatedMinimalVideo, importedAt: current.importedAt),
      .init(drawings: [data], style: .minimal, importedAt: nil),
    ]
    for request in pending {
      ShareCardPreview(request: request).share(displayed: current, current: current) { _ in
        Issue.record("Shared before the preview loaded")
      }
    }
  }

  @Test func aPhotoReplacedByLinesCannotShareUntilTheSheetRedraws() throws {
    let displayed = ShareCardPreview.Request(drawings: [try drawing(kept)], style: .minimal, importedAt: nil)
    let current = ShareCardPreview.Request(drawings: [try JSONEncoder().encode([line])], style: .minimal, importedAt: nil)
    ShareCardPreview(request: displayed).share(displayed: displayed, current: current) { _ in
      Issue.record("Shared a drawing the sheet has not shown")
    }
  }

  @Test func aCardWithoutKeptPhotosCanShareImmediately() throws {
    let plain = try JSONEncoder().encode([line])
    let traced = try drawing(PhotoLink(role: .traced))
    for request in [
      ShareCardPreview.Request(drawings: [], style: .yearGridJoodles, importedAt: nil),
      .init(drawings: [plain, traced], style: .monthGrid, importedAt: nil),
    ] {
      var shared: ShareCardPictures?
      let latest = ShareCardPreview.Request(drawings: request.drawings, style: request.style, importedAt: .now)
      ShareCardPreview().share(displayed: request, current: latest) { shared = $0 }
      #expect(shared?.isEmpty == true)
    }
  }

  @Test func anExcerptVideoSharesTheReplayPhoto() async throws {
    let store = try store()
    let data = try savedDrawing(.kept, color: blue, in: store)
    let request = ShareCardPreview.Request(drawings: [data], style: .animatedMinimalVideo, importedAt: nil)
    let pictures = await ShareCardPicture.load(request.drawings, for: request.style, in: store)
    let previews = ShareCardPreviews(replay: ShareCardPreview(request: request, pictures: pictures))
    let selection = previews.selection(for: .animatedExcerptVideo, scope: .day)
    let current = ShareCardPreview.Request(drawings: [data], style: selection.style, importedAt: nil)
    var shared: ShareCardPictures?
    selection.preview.share(displayed: current, current: current) { shared = $0 }
    guard case .replay(let photo) = shared?[data] else { throw CocoaError(.featureUnsupported) }
    #expect(try near(blue, photo.pixel(atX: 10, y: 10)))
  }

  @Test func anUnreadablePhotoLeavesTheCardReadyWithLinesOnly() async throws {
    let store = try store()
    let context = ModelContext(store)
    context.insert(DoodlePhoto(photoID: kept.photoID, imageData: Data([1]), createdAt: .now, role: "kept"))
    try context.save()
    let request = ShareCardPreview.Request(drawings: [try drawing(kept)], style: .minimal, importedAt: nil)
    let pictures = await ShareCardPicture.load(request.drawings, for: request.style, in: store)
    var shared: ShareCardPictures?
    ShareCardPreview(request: request, pictures: pictures).share(displayed: request, current: request) { shared = $0 }
    #expect(shared?.isEmpty == true)
  }

  @MainActor @Test(.serialized, arguments: [false, true])
  func theFileIncludesTheSwipedPhotoAndExcludesAPhotoThatArrivedAfterThePreview(reduced: Bool) async throws {
    let store = try store()
    let entry = DayEntry(body: "", calendarDate: day, drawingData: try drawing(kept))
    let visible = try savedDrawing(.kept, color: red, in: store)
    store.mainContext.insert(entry)
    let other = DayEntry(body: "", calendarDate: "2026-12-23", drawingData: visible)
    let green = [0, 255, 0]
    other.appendDoodle(drawingData: try savedDrawing(.kept, color: green, in: store), thumbnail20: nil, thumbnail200: nil)
    store.mainContext.insert(other)
    try store.mainContext.save()
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let button = ShareButton()
    let sheet = ShareCardSelectorView(entry: entry, date: day.displayDate)
      .modelContainer(store)
      .buttonStyle(button)
      .environment(\._accessibilityReduceMotion, reduced)
      .defaultAppStorage(defaults)
    let host = try HostedView(sheet, size: CGSize(width: 402, height: 780))
    defer { host.close() }

    func picker(in view: UIView) -> UISegmentedControl? {
      view as? UISegmentedControl ?? view.subviews.compactMap { picker(in: $0) }.first
    }
    func show(_ period: ShareCardScope, in host: HostedView, expecting color: [Int]) async throws {
      for _ in 0..<50 where picker(in: host.window) == nil { try await Task.sleep(for: .milliseconds(50)) }
      let scope = try #require(picker(in: host.window))
      scope.selectedSegmentIndex = try #require(ShareCardScope.allCases.firstIndex(of: period))
      scope.sendActions(for: .valueChanged)
      try await Task.sleep(for: .milliseconds(300))
      for _ in 0..<50 {
        if try host.image().pixelCount(of: color) > 100 { return }
        try await Task.sleep(for: .milliseconds(50))
      }
      Issue.record("The expected photo did not appear")
    }
    try await show(.month, in: host, expecting: red)
    let pan = try #require(host.window.doodlePans.first)
    #expect(pan.gestureRecognizer(pan.pan, shouldBeRequiredToFailBy: UIPanGestureRecognizer()))
    #expect(!pan.gestureRecognizer(pan.pan, shouldBeRequiredToFailBy: UITapGestureRecognizer()))
    try #require(try host.image().pixelCount(of: red) > 100)
    pan.handle(.began, -50, 0)
    let existing = try shareFiles()
    let duringDrag = try #require(button.action.tap)
    duringDrag()
    try await Task.sleep(for: .milliseconds(350))
    #expect(try shareFiles() == existing)
    pan.handle(.began, -50, 0)
    pan.handle(.ended, -120, 0)
    pan.handle(.ended, -120, 0)
    try await Task.sleep(for: .milliseconds(700))
    try await show(.week, in: host, expecting: green)
    try await show(.month, in: host, expecting: green)
    let last = try #require(host.window.doodlePans.first)
    last.handle(.began, -50, 0)
    last.handle(.ended, -120, 0)
    try await Task.sleep(for: .milliseconds(700))
    let preview = try host.image()
    try #require(try preview.pixelCount(of: green) > 100)
    #expect(try preview.pixelCount(of: blue) == 0)
    let context = ModelContext(store)
    context.insert(DoodlePhoto(photoID: kept.photoID, imageData: try jpeg(blue), createdAt: .now, role: "kept"))
    try context.save()

    let tap = try #require(button.action.tap)
    tap()
    for _ in 0..<50 {
      try await Task.sleep(for: .milliseconds(50))
      if let file = try shareFiles().subtracting(existing).first,
         let image = UIImage(contentsOfFile: file.path)?.cgImage {
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(try image.pixelCount(of: green) > 1_000)
        #expect(try image.pixelCount(of: red) == 0)
        #expect(try image.pixelCount(of: blue) == 0)
        host.close()
        let reopened = ShareCardSelectorView(entry: entry, date: day.displayDate)
          .modelContainer(store)
          .defaultAppStorage(defaults)
        let next = try HostedView(reopened, size: CGSize(width: 402, height: 780))
        defer { next.close() }
        try await show(.month, in: next, expecting: red)
        #expect(try next.image().pixelCount(of: green) == 0)
        return
      }
    }
    Issue.record("No card was exported")
  }

  private func shareFiles() throws -> Set<URL> {
    let files = try FileManager.default.contentsOfDirectory(at: .temporaryDirectory, includingPropertiesForKeys: nil)
    return Set(files.filter { $0.lastPathComponent.hasPrefix("Joodle-") && $0.pathExtension == "png" })
  }

  // The square of the photo on the card, without a mood border.
  @MainActor @Test(arguments: [
    (.minimal, CGRect(x: 160, y: 160, width: 760, height: 760)),
    (.weekGrid, CGRect(x: 94, y: 295, width: 92, height: 92)),
    (.weekMoodDoodles, CGRect(x: 94, y: 295, width: 92, height: 92)),
    (.monthGrid, CGRect(x: 74, y: 503, width: 98, height: 98)),
  ] as [(ShareCardStyle, CGRect)])
  func thePreviewShowsTheSameCropAsTheFile(style: ShareCardStyle, square: CGRect) async throws {
    let store = try store()
    let entry = DayEntry(body: "", calendarDate: "2026-03-09", drawingData: try gradientDrawing(in: store))
    let drawing = try #require(entry.drawingData)
    let pictures = await ShareCardPicture.load([drawing], for: style, in: store)
    let moods = style.moods(from: ["2026-03-09": .good], today: "2026-03-09")
    let date = entry.displayDate
    let view = Group {
      if style.isWeekStyle {
        WeekGridView(year: 2026, weekStartDate: date, startOfWeek: "monday", entries: [entry], showWatermark: false, moods: moods)
      } else if style.isMonthStyle {
        MonthGridView(year: 2026, month: 3, startOfWeek: "monday", entries: [entry], showWatermark: false, moods: moods)
      } else {
        MinimalView(entry: entry, date: date, highResDrawing: nil, showWatermark: false, moods: moods)
      }
    }
    .frame(width: style.cardSize.width / 3, height: style.cardSize.height / 3)
    .environment(\.shareCardPictures, pictures)
    .environment(\.colorScheme, .light)
    let renderer = ImageRenderer(content: view)
    renderer.scale = 3
    let preview = try #require(renderer.cgImage)
    let file = try await card(style, entry: entry, mood: .good, in: store, showWatermark: false)
    let inner = try #require(file.cropping(to: CGRect(origin: CGPoint(x: 60, y: 60), size: style.cardSize)))
    // Preview and export round the edges of the cell to different pixels.
    let inside = square.insetBy(dx: 1, dy: 1)
    let photo = try #require(inner.cropping(to: inside))
    #expect(try photo.pixelCount(of: [255, 255, 255]) < photo.width * photo.height / 3)
    #expect(try difference(#require(preview.cropping(to: inside)), photo) < 3)
  }

  @MainActor @Test func aPhotoThatArrivesWhileTheCardIsOpenIsLoaded() async throws {
    let store = try store()
    let link = PhotoLink(role: .kept)
    let entry = DayEntry(body: "", calendarDate: day, drawingData: try drawing(link))
    let shown = Shown(drawings: [try #require(entry.drawingData)])
    let host = try HostedView(OpenCard(shown: shown).modelContainer(store), size: CGSize(width: 10, height: 10))
    defer { host.close() }
    try await Task.sleep(for: .milliseconds(300))
    #expect(shown.pictures.isEmpty)
    let context = ModelContext(store)
    context.insert(DoodlePhoto(photoID: link.photoID, imageData: try jpeg(blue), createdAt: .now, role: "kept"))
    try context.save()
    let previous = CloudSyncManager.shared.lastImportEnd
    defer { CloudSyncManager.shared.lastImportEnd = previous }
    CloudSyncManager.shared.lastImportEnd = .now
    for _ in 0..<40 where shown.pictures.isEmpty { try await Task.sleep(for: .milliseconds(50)) }
    #expect(shown.pictures.count == 1)
  }

  @MainActor @Test func afterAnImportTheFirstBatchCanShareTheChosenPhoto() async throws {
    let store = try store()
    let first = try savedDrawing(.kept, color: red, in: store)
    let second = try savedDrawing(.kept, color: blue, in: store)
    let entry = DayEntry(body: "", calendarDate: day, drawingData: first)
    entry.appendDoodle(drawingData: second, thumbnail20: nil, thumbnail200: nil)
    let choices = ShareDoodleChoices()
    let shown = Shown(drawings: [first])
    let card = OpenCard(shown: shown, grid: [entry.doodles], selection: {
      choices.entries(for: .weekGrid, week: [entry], month: []).compactMap(\.drawingData)
    })
    let host = try HostedView(card.modelContainer(store), size: CGSize(width: 10, height: 10))
    defer { host.close() }
    for _ in 0..<40 where shown.batches.count < 2 { try await Task.sleep(for: .milliseconds(50)) }
    choices.choose(1, in: entry)
    try await Task.sleep(for: .milliseconds(200))
    #expect(shown.batches.count == 2)

    let previous = CloudSyncManager.shared.lastImportEnd
    defer { CloudSyncManager.shared.lastImportEnd = previous }
    let importedAt = Date.now
    CloudSyncManager.shared.lastImportEnd = importedAt
    for _ in 0..<40 where shown.batches.count < 4 { try await Task.sleep(for: .milliseconds(50)) }
    try #require(shown.batches.count == 4)
    let preview = shown.batches[2]
    #expect(Set(preview.pictures.keys) == [second])
    #expect(Set(shown.pictures.keys) == [first, second])
    let request = ShareCardPreview.Request(
      drawings: [first], style: .weekGrid, importedAt: importedAt, grid: [entry.doodles])
    var file: ShareCardPictures?
    preview.share(displayed: request, current: request, selected: [second]) { file = $0 }
    #expect(file?[second] != nil)
  }

  @MainActor @Test func anotherWeekLoadsItsPhotosAndIgnoresTheOneBefore() async throws {
    let store = try store()
    let slow = try gradientDrawing(side: 2048, in: store)
    let quick = try savedDrawing(.kept, color: blue, in: store)
    let shown = Shown(drawings: [slow])
    let host = try HostedView(OpenCard(shown: shown).modelContainer(store), size: CGSize(width: 10, height: 10))
    defer { host.close() }
    try await Task.sleep(for: .milliseconds(5))
    shown.drawings = [quick]
    for _ in 0..<40 where shown.pictures[quick] == nil { try await Task.sleep(for: .milliseconds(50)) }
    try await Task.sleep(for: .milliseconds(300))
    #expect(Set(shown.pictures.keys) == [quick])
  }

  @MainActor @Test func theSamePhotoIsLoadedAgainForACardOfAnotherSize() async throws {
    let store = try store()
    let drawing = try savedDrawing(.kept, color: blue, in: store)
    let shown = Shown(drawings: [drawing])
    let host = try HostedView(OpenCard(shown: shown).modelContainer(store), size: CGSize(width: 10, height: 10))
    defer { host.close() }
    for style in [ShareCardStyle.weekGrid, .minimal] {
      shown.style = style
      var width: Int?
      for _ in 0..<40 where width != style.drawingPixels {
        try await Task.sleep(for: .milliseconds(50))
        if case .finished(let picture) = shown.pictures[drawing] { width = picture.photo.width }
      }
      #expect(width == style.drawingPixels)
    }
  }

  @MainActor @Test func theSheetShowsThePhotoOfItsDay() async throws {
    let store = try store()
    let entry = DayEntry(body: "", calendarDate: day, drawingData: try savedDrawing(.kept, color: blue, in: store))
    let view = ShareCardSelectorView(entry: entry, date: day.displayDate).modelContainer(store)
    let host = try HostedView(view, size: CGSize(width: 402, height: 780))
    defer { host.close() }
    var seen = 0
    for _ in 0..<40 where seen < 5_000 {
      try await Task.sleep(for: .milliseconds(100))
      seen = try host.image().pixelCount(of: blue)
    }
    #expect(seen > 5_000)
  }

  @MainActor @Test(arguments: ["finished", "nothing to draw", "writer stopped"])
  func aVideoExportThatGivesNoFileReportsTheFailure(_ outcome: String) async {
    var failed = false
    let file = URL.temporaryDirectory.appendingPathComponent("video.mp4")
    let url = await ShareCardSelectorView.exportVideo(failed: Binding { failed } set: { failed = $0 }) {
      if outcome == "writer stopped" { throw CocoaError(.fileWriteUnknown) }
      return outcome == "finished" ? file : nil
    }
    #expect(url == (outcome == "finished" ? file : nil))
    #expect(failed == (outcome != "finished"))
  }

  @MainActor @Test(arguments: [true, false])
  func aVideoPreviewReplaysTheLinesOnTheStillPhotoOrShowsThemAll(replays: Bool) async throws {
    let host = try await videoPreview(replays: replays, wiggles: false)
    defer { host.close() }
    var last = [Bool]()
    for _ in 0..<30 {
      try await Task.sleep(for: .milliseconds(100))
      let image = try host.image()
      #expect(try near(blue, image.pixel(atX: 10, y: 170)))
      last.append(try near(theme, image.pixel(atX: 170, y: 300)))
    }
    #expect(last.contains(true))
    #expect(last.contains(false) == replays)
  }

  @MainActor @Test(arguments: [true, false])
  func aWigglyVideoPreviewMovesTheFinishedLines(wiggles: Bool) async throws {
    let host = try await videoPreview(replays: false, wiggles: wiggles)
    defer { host.close() }
    try await Task.sleep(for: .milliseconds(300))
    let first = try host.image()
    var moved = false
    for _ in 0..<10 {
      try await Task.sleep(for: .milliseconds(100))
      moved = try moved || difference(first, host.image()) > 0
    }
    #expect(moved == wiggles)
  }

  @MainActor private func videoPreview(replays: Bool, wiggles: Bool) async throws -> HostedView {
    let store = try store()
    let drawing = try savedDrawing(.kept, color: blue, in: store)
    let pictures = await ShareCardPicture.load([drawing], for: .animatedMinimalVideo, in: store)
    let view = DrawingPreviewView(
      entry: DayEntry(body: "", calendarDate: day, drawingData: drawing), highResDrawing: nil, size: 342, scale: 1,
      animateDrawing: replays, looping: replays)
      .environment(\.shareCardPictures, pictures)
      .environment(\.forcesWiggleAnimation, wiggles)
    return try HostedView(view, size: CGSize(width: 342, height: 342), style: .dark)
  }

  // MARK: - Video

  @MainActor @Test func aVideoNeedsAnEntryWithADrawing() async throws {
    for entry in [nil, DayEntry(body: "", calendarDate: day), DayEntry(body: "", calendarDate: day, drawingData: Data())] {
      let url = try await ShareCardRenderer.shared.renderAnimatedVideo(
        style: .animatedMinimalVideo, entry: entry, date: day.displayDate, colorScheme: .light, pictures: [:])
      #expect(url == nil)
    }
  }

  @MainActor @Test(arguments: [(.animatedMinimalVideo, .minimal), (.animatedExcerptVideo, .excerpt)] as [(ShareCardStyle, ShareCardStyle)])
  func aVideoStartsWithThePhotoAloneAndEndsWithThePictureOfTheCard(style: ShareCardStyle, still: ShareCardStyle) async throws {
    let store = try store()
    let drawing = try savedDrawing(.kept, color: blue, in: store)
    let entry = DayEntry(body: "A note", calendarDate: day, drawingData: drawing)
    let frames = try #require(await frames(style, entry: entry, in: store))
    let first = try #require(frames.image(0)?.cgImage)
    let last = try #require(frames.image(frames.count - 1)?.cgImage)
    let side = style.drawingPixels
    let square = CGRect(x: (1080 - side) / 2, y: style.includesExcerpt ? 160 : 140, width: side, height: side)
      .insetBy(dx: 60, dy: 60)
    let start = try #require(first.cropping(to: square))
    #expect(try start.pixelCount(of: blue) == start.width * start.height)
    let finished = await ShareCardPicture.load([drawing], for: still, in: store)
    guard case .finished(let picture) = finished[drawing] else { throw CocoaError(.featureUnsupported) }
    let expected = try #require(flat(picture).cropping(to: CGRect(x: 60, y: 60, width: side - 120, height: side - 120)))
    #expect(try difference(#require(last.cropping(to: square)), expected) < 0.5)
    // 5.2 canvas points beside the center of the dot, whose outline ends at 4.5.
    let unit = CGFloat(side) / 342
    let beside = CGPoint(x: CGFloat(1080 - side) / 2 + 175.2 * unit, y: (style.includesExcerpt ? 160 : 140) + 170 * unit)
    #expect(try near(blue, last.pixel(atX: Int(beside.x), y: Int(beside.y))))
  }

  @MainActor @Test func aDarkVideoDrawsTheLinesInTheLightShadeOfTheTheme() async throws {
    let store = try store()
    let drawing = try savedDrawing(.kept, color: blue, in: store)
    let entry = DayEntry(body: "", calendarDate: day, drawingData: drawing)
    let frames = try #require(await frames(.animatedMinimalVideo, entry: entry, in: store, colorScheme: .dark))
    let last = try #require(frames.image(frames.count - 1)?.cgImage)
    #expect(try near(theme, last.pixel(atX: 140 + 170 * 800 / 342, y: 140 + 300 * 800 / 342)))
  }

  @MainActor @Test func aWigglyVideoMovesTheLinesButNotThePhoto() async throws {
    let store = try store()
    let entry = DayEntry(body: "", calendarDate: day, drawingData: try gradientDrawing(in: store))
    let frames = try #require(await frames(.animatedWigglyMinimalVideo, entry: entry, in: store))
    // The boil has seven states a second, so frame 0 and 5 are two of them.
    let one = try #require(frames.image(0)?.cgImage)
    let two = try #require(frames.image(5)?.cgImage)
    let photo = CGRect(x: 200, y: 700, width: 600, height: 200)
    let lines = CGRect(x: 160, y: 200, width: 700, height: 80)
    #expect(try difference(#require(one.cropping(to: photo)), #require(two.cropping(to: photo))) == 0)
    #expect(try difference(#require(one.cropping(to: lines)), #require(two.cropping(to: lines))) > 1)
  }

  @MainActor @Test func aVideoFileHoldsEveryFrameAndNothingElse() async throws {
    let store = try store()
    let drawing = try savedDrawing(.kept, color: blue, in: store)
    let entry = DayEntry(body: "", calendarDate: day, drawingData: drawing)
    let pictures = await ShareCardPicture.load([drawing], for: .animatedMinimalVideo, in: store)
    var progress = [Double]()
    let url = try #require(try await ShareCardRenderer.shared.renderAnimatedVideo(
      style: .animatedMinimalVideo, entry: entry, date: day.displayDate, colorScheme: .light, pictures: pictures,
      progressCallback: { progress.append($0) }))
    defer { try? FileManager.default.removeItem(at: url) }
    let asset = AVURLAsset(url: url)
    let frames = try #require(await frames(.animatedMinimalVideo, entry: entry, in: store))
    #expect(try await asset.load(.duration).seconds == Double(frames.count) / Double(ShareCardStyle.animatedMinimalVideo.animationConfig.frameRate))
    #expect(progress == progress.sorted() && progress.count == frames.count + 1)
    #expect(try await asset.load(.metadata).isEmpty)
    let tracks = try await asset.load(.tracks)
    #expect(tracks.map(\.mediaType) == [.video])
  }

  // MARK: - Fixtures

  /// Lines at the top and bottom with a dot between, on a photo of one color when there is one.
  func savedDrawing(_ role: PhotoLink.Role?, color: [Int]?, in store: ModelContainer) throws -> Data {
    let strokes = [
      PathData(points: [CGPoint(x: 10, y: 40), CGPoint(x: 330, y: 40)]),
      PathData(points: [CGPoint(x: 170, y: 170)], isDot: true),
      PathData(points: [CGPoint(x: 10, y: 300), CGPoint(x: 330, y: 300)]),
    ]
    guard let role else { return try JSONEncoder().encode(strokes) }
    let link = PhotoLink(role: role)
    let context = ModelContext(store)
    context.insert(DoodlePhoto(
      photoID: link.photoID, imageData: try color.map(jpeg), createdAt: .now, role: role.rawValue))
    try context.save()
    return try drawing(link, lines: strokes)
  }

  /// A photo that is different everywhere, moved and turned as a person would.
  private func gradientDrawing(side: Int = 600, in store: ModelContainer) throws -> Data {
    let link = PhotoLink(role: .kept, zoom: 1.4, radians: 0.4, dx: 20, dy: -12)
    let context = ModelContext(store)
    context.insert(DoodlePhoto(
      photoID: link.photoID, imageData: try DoodlePhotoJPEG(square: gradient(side: side)).data, createdAt: .now, role: "kept"))
    try context.save()
    let points = stride(from: 10, through: 330, by: 8).map { CGPoint(x: $0, y: 40) }
    return try drawing(link, lines: [PathData(points: points)])
  }

  private func gradient(side: Int) throws -> CGImage {
    let space = CGColorSpaceCreateDeviceRGB()
    let context = try #require(CGContext(
      data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0, space: space,
      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    let colors = [CGColor(red: 1, green: 0.2, blue: 0, alpha: 1), CGColor(red: 0, green: 0.3, blue: 1, alpha: 1)]
    let gradient = try #require(CGGradient(colorsSpace: space, colors: colors as CFArray, locations: nil))
    context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: side, y: side), options: [])
    return try #require(context.makeImage())
  }

  private func jpeg(_ color: [Int]) throws -> Data {
    let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
    let context = try #require(CGContext(
      data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0, space: space,
      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
    context.setFillColor(red: CGFloat(color[0]) / 255, green: CGFloat(color[1]) / 255, blue: CGFloat(color[2]) / 255, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
    let square = try #require(context.makeImage())
    return try DoodlePhotoJPEG(square: square).data
  }

  @MainActor private func card(
    _ style: ShareCardStyle, drawing: Data, mood: Mood? = .good, on date: CalendarDate? = nil, in store: ModelContainer,
    colorScheme: ColorScheme = .light
  ) async throws -> CGImage {
    let entry = DayEntry(body: "", calendarDate: date ?? day, drawingData: drawing)
    return try await card(style, entry: entry, mood: mood, in: store, colorScheme: colorScheme)
  }

  /// Render the file as the share button does.
  @MainActor private func card(
    _ style: ShareCardStyle, entry: DayEntry, mood: Mood? = .good, in store: ModelContainer, colorScheme: ColorScheme = .light,
    showWatermark: Bool = true
  ) async throws -> CGImage {
    let date = try #require(entry.calendarDate)
    let drawing = try #require(entry.drawingData)
    let pictures = await ShareCardPicture.load([drawing], for: style, in: store)
    let moods = style.moods(from: mood.map { [entry.dateString: $0] } ?? [:], today: entry.dateString)
    let renderer = ShareCardRenderer.shared
    let image = if style.isWeekStyle {
      renderer.renderWeekGridCard(
        style: style, year: date.year, weekStartDate: date.displayDate, startOfWeek: "monday", entries: [entry],
        moods: moods, pictures: pictures, colorScheme: colorScheme, showWatermark: showWatermark)
    } else if style.isMonthStyle {
      renderer.renderMonthGridCard(
        style: style, year: date.year, month: date.month, startOfWeek: "monday", entries: [entry], moods: moods,
        pictures: pictures, colorScheme: colorScheme, showWatermark: showWatermark)
    } else {
      renderer.renderCard(
        style: style, entry: entry, date: date.displayDate, moods: moods, pictures: pictures, colorScheme: colorScheme,
        showWatermark: showWatermark)
    }
    return try #require(image?.cgImage)
  }

  @MainActor private func frames(
    _ style: ShareCardStyle, entry: DayEntry, in store: ModelContainer, colorScheme: ColorScheme = .light
  ) async throws -> AnimatedDrawingRenderer.CardFrames? {
    let drawing = try #require(entry.drawingData)
    let pictures = await ShareCardPicture.load([drawing], for: style, in: store)
    return AnimatedDrawingRenderer().cardFrames(
      entry: entry, date: entry.displayDate, style: style, colorScheme: colorScheme, showWatermark: false, pictures: pictures)
  }

  // MARK: - Pixels

  /// The light shade of the theme color for a doodle of `day`.
  private var theme: [Int] { Color.appDrawingColor(forMonth: day.month).lightBytes.map(Int.init) }

  /// The picture with its lines in the theme color.
  @MainActor private func flat(_ picture: PhotoPicture) throws -> CGImage {
    let side = CGFloat(picture.photo.width)
    let view = Image(decorative: picture.photo, scale: 1)
      .overlay { PhotoLines(mask: picture.lines, color: .appDrawingColor(forMonth: day.month)) }
      .frame(width: side, height: side)
    return try #require(ImageRenderer(content: view).cgImage)
  }

  private func near(_ rgb: [Int], _ pixel: [UInt8]) -> Bool {
    zip(rgb, pixel).allSatisfy { abs($0 - Int($1)) <= 6 }
  }

  /// Return the mean difference of two images per channel, in levels of 255.
  private func difference(_ one: CGImage, _ two: CGImage) throws -> Double {
    try #require(one.width == two.width && one.height == two.height)
    let total = zip(try one.bytes(), try two.bytes()).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
    return Double(total) / Double(one.width * one.height * 4)
  }
}

/// What an open card shows, and which pictures it has loaded for that.
@Observable private final class Shown {
  var drawings: [Data]
  var style = ShareCardStyle.weekGrid
  var batches: [ShareCardPreview] = []
  var preview = ShareCardPreview() { didSet { batches.append(preview) } }
  var pictures: ShareCardPictures { preview.pictures }

  init(drawings: [Data]) { self.drawings = drawings }
}

private struct OpenCard: View {
  @Bindable var shown: Shown
  var grid: [[Doodle]] = []
  var selection: (() -> [Data])?
  @Environment(\.cloudSyncManager) private var sync

  var body: some View {
    Color.white
      .modifier(ShareCardPictureLoader(
        request: .init(drawings: shown.drawings, style: shown.style, importedAt: sync.lastImportEnd, grid: grid),
        preview: $shown.preview, selection: selection))
  }
}

/// The share button fills the remaining width beside the circular buttons.
private struct ShareButton: PrimitiveButtonStyle {
  final class Action { var tap: (() -> Void)? }
  let action = Action()

  func makeBody(configuration: Configuration) -> some View {
    configuration.label.background {
      GeometryReader { geometry in
        let _ = capture(configuration, size: geometry.size)
        Color.clear
      }
    }
  }

  private func capture(_ configuration: Configuration, size: CGSize) {
    if size.height == 56 && size.width > 56 { action.tap = configuration.trigger }
  }
}
