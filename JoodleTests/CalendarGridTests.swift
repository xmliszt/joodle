import Foundation
import SwiftData
import SwiftUI
import Testing
import UIKit
@testable import Joodle

@MainActor
struct CalendarGridTests {
  @Test func initialScrollAnchorFollowsTodayOnlyInTheCurrentYear() {
    for year in [2026, 2028] {
      let items = AppDataProvider(selectedYear: year).itemsInYear
      for (index, item) in items.enumerated() {
        let anchor = CalendarGridHelper.initialScrollAnchor(for: year, today: item.date)
        #expect(anchor.y == CGFloat(index) / CGFloat(items.count - 1))
        #expect(CalendarGridHelper.initialScrollAnchor(for: year - 1, today: item.date) == .top)
      }
    }
  }

  @Test func scrollTargetsAndTapsAgreeAcrossTheYear() throws {
    for year in [2026, 2028] {
      let provider = AppDataProvider(selectedYear: year)
      let items = provider.itemsInYear
      #expect(items.count == (year == 2028 ? 366 : 365))
      let columns = CalendarGridHelper.columns
      let padding: CGFloat = 40
      let width: CGFloat = 402
      let spacing = CalendarGridHelper.calculateSpacing(
        containerWidth: width, horizontalPadding: padding, columns: columns)
      let pitch = spacing + CalendarGridHelper.dotSize
      let offset = CalendarGridHelper.leadingEmptySlots(for: year)
      for (index, item) in items.enumerated() {
        let row = try #require(provider.gridRow(for: item.id))
        let column = (index + offset) % columns
        let center = CGPoint(
          x: padding + CGFloat(column) * pitch + CalendarGridHelper.dotSize / 2,
          y: CGFloat(row) * pitch + CalendarGridHelper.dotSize / 2)
        let tapped = CalendarGridHelper.itemId(
          at: center, containerWidth: width, horizontalPadding: padding, columns: columns,
          year: year, items: items)
        #expect(tapped == item.id)
      }
      #expect(provider.gridRow(for: "missing") == nil)
    }
  }

  private func makeContainer() throws -> ModelContainer {
    let schema = Schema([DayEntry.self])
    let config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true, cloudKitDatabase: .none)
    return try ModelContainer(for: schema, configurations: [config])
  }

  private let drawing = Data(#"[{"points":[[20,20],[320,320]],"isDot":false}]"#.utf8)

  @Test func yearShareRendersEveryDayWithTheLatestDrawing() throws {
    let container = try makeContainer()
    let context = ModelContext(container)
    let provider = AppDataProvider(selectedYear: 2026)
    let entries = provider.itemsInYear.enumerated().map { index, item in
      DayEntry(body: "Day \(index)", createdAt: item.date, drawingData: drawing)
    }
    for entry in entries { context.insert(entry) }
    context.insert(DayEntry(body: "Other year", calendarDate: CalendarDate(year: 2025, month: 12, day: 31)))
    try context.save()

    let first = try #require(entries.first)
    let replacement = Data(#"[{"points":[[20,320],[320,20]],"isDot":false}]"#.utf8)
    first.updateDoodle(at: 0, drawingData: replacement, thumbnail20: nil, thumbnail200: nil)
    try context.save()
    let shared = ShareCardRenderer.shared.loadEntriesForYear(2026, from: ModelContext(container))
    #expect(shared.count == 365)
    #expect(Set(shared.map(\.dateString)) == Set(entries.map(\.dateString)))
    #expect(shared.first { $0.dateString == "2026-01-01" }?.drawingData == replacement)
    #expect(shared.first { $0.dateString == "2026-12-31" }?.drawingData == entries.last?.drawingData)

    let image = try #require(ShareCardRenderer.shared.renderYearGridCard(
      style: .yearGridJoodlesOnly, year: 2026, percentage: nil, entries: shared,
      colorScheme: .light, showWatermark: false)?.cgImage)
    let width = image.width
    let height = image.height
    var pixels = [UInt8](repeating: 255, count: width * height)
    try pixels.withUnsafeMutableBytes { buffer in
      let canvas = try #require(CGContext(
        data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
        bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
      canvas.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
    }
    var rows: [Set<Int>] = []
    var lastY = 0
    for y in 210..<(height - 120) {
      for x in 120..<(width - 120) where pixels[y * width + x] < 253 {
        if y - lastY > 4 { rows.append([]) }
        rows[rows.count - 1].insert(Int(round(Double(x - 131) / 46.9)))
        lastY = y
      }
    }
    #expect(rows == Array(repeating: Set(0..<21), count: 17) + [Set(0..<8)])
  }

  @Test(arguments: [true, false])
  func selectionAndSharingPreserveDuplicateContent(drawingFirst: Bool) throws {
    let container = try makeContainer()
    let context = ModelContext(container)
    let date = CalendarDate(year: 2026, month: 7, day: 14)
    let body = String(repeating: "note", count: 40)
    let text = DayEntry(body: body, calendarDate: date)
    let doodle = DayEntry(body: "", calendarDate: date, drawingData: drawing)
    let empty = DayEntry(body: "", calendarDate: date)
    let records = drawingFirst ? [doodle, text, empty] : [empty, text, doodle]
    for record in records { context.insert(record) }
    try context.save()

    let matches = DayEntry.entries(for: date.displayDate, in: records)
    #expect(DayEntry.entriesByDate(records)[date.dateString] === doodle)
    #expect(DayEntry.preferredEntry(for: date.displayDate, in: records) === doodle)
    let selected = try #require(matches.min(by: DayEntry.prefers))
    #expect(selected === doodle)
    #expect(selected.entryForSharingDoodle(at: 0).drawingData == drawing)
    let year = ShareCardRenderer.shared.loadEntriesForYear(2026, from: context)
    #expect(year.count == 1)
    #expect(year.first?.drawingData == drawing)

    DayEntry.mergeSelectedDuplicates(matches, in: context)
    let merged = try ModelContext(container).fetch(FetchDescriptor<DayEntry>())
    #expect(merged.count == 1)
    #expect(merged.first?.body == body)
    #expect(merged.first?.drawingData == drawing)
    try DayEntry.NoteDraft(date: date.displayDate, entry: selected, initialText: body).save("", in: context)
    let reopened = try ModelContext(container).fetch(FetchDescriptor<DayEntry>())
    #expect(reopened.count == 1)
    #expect(reopened.first?.body == "")
    #expect(reopened.first?.drawingData == drawing)
  }

  @Test func clearingAnOpenNoteAfterAnImportOnlyRemovesThatNote() throws {
    let container = try makeContainer()
    let context = ModelContext(container)
    let date = CalendarDate(year: 2026, month: 7, day: 14)
    let text = DayEntry(body: "Draft", calendarDate: date)
    context.insert(text)
    try context.save()
    context.insert(DayEntry(body: "Imported", calendarDate: date, drawingData: drawing))
    try context.save()
    try DayEntry.NoteDraft(date: date.displayDate, entry: text, initialText: "Draft").save("", in: context)
    let saved = try ModelContext(container).fetch(FetchDescriptor<DayEntry>())
    #expect(saved.count == 1)
    #expect(saved.first?.body == "Imported")
    #expect(saved.first?.drawingData == drawing)
  }

  /// Save `context`, except on the call with the number `failing`.
  private func commit(failing: Int) -> (ModelContext) throws -> Void {
    var calls = 0
    return { context in
      calls += 1
      if calls == failing { throw CocoaError(.fileWriteOutOfSpace) }
      try context.save()
    }
  }

  @Test(arguments: [true, false])
  func aFailedNoteSaveDoesNotPutAReplacedDrawingBack(existingDay: Bool) throws {
    let container = try makeContainer()
    let context = ModelContext(container)
    let date = CalendarDate(year: 2026, month: 7, day: 14)
    let entry = existingDay ? DayEntry(body: "Old", calendarDate: date, drawingData: Data([1])) : nil
    if let entry { context.insert(entry) }
    try context.save()
    let draft = DayEntry.NoteDraft(date: date.displayDate, entry: entry, initialText: entry?.body ?? "")
    #expect(throws: CocoaError.self) { try draft.save("New", in: context, commit: commit(failing: 1)) }
    #expect(!context.hasChanges)

    let writer = ModelContext(container)
    if let imported = try DayEntry.records(on: date, in: writer).first {
      imported.updateDoodle(at: 0, drawingData: Data([2]), thumbnail20: nil, thumbnail200: nil)
    }
    try writer.save()
    try context.save()
    let kept = try DayEntry.records(on: date, in: ModelContext(container))
    #expect(kept.map(\.body) == (existingDay ? ["Old"] : []))
    #expect(kept.map(\.drawingData) == (existingDay ? [Data([2])] : []))

    #expect(try draft.save("New", in: context))
    let saved = try DayEntry.records(on: date, in: ModelContext(container))
    #expect(saved.map(\.body) == ["New"])
    #expect(saved.map(\.drawingData) == [existingDay ? Data([2]) : nil])
  }

  @Test func aFailedNoteSaveKeepsAnotherPendingChange() throws {
    let container = try makeContainer()
    let context = ModelContext(container)
    let date = CalendarDate(year: 2026, month: 7, day: 14)
    context.insert(DayEntry(body: "Other day", calendarDate: CalendarDate(year: 2026, month: 7, day: 15)))
    let draft = DayEntry.NoteDraft(date: date.displayDate, entry: nil, initialText: "")
    #expect(throws: CocoaError.self) { try draft.save("New", in: context, commit: commit(failing: 2)) }
    #expect(try ModelContext(container).fetch(FetchDescriptor<DayEntry>()).map(\.body) == ["Other day"])
  }

  @Test func anUnchangedNoteClosesWhenNothingCanBeSaved() throws {
    let context = ModelContext(try makeContainer())
    let date = CalendarDate(year: 2026, month: 7, day: 14)
    context.insert(DayEntry(body: "Other day", calendarDate: CalendarDate(year: 2026, month: 7, day: 15)))
    let draft = DayEntry.NoteDraft(date: date.displayDate, entry: nil, initialText: "")
    #expect(try !draft.save("", in: context, commit: commit(failing: 1)))
  }

  @Test func aFailedMergeLeavesTheEntriesApartAndKeepsAPendingChange() throws {
    let container = try makeContainer()
    let context = ModelContext(container)
    let date = CalendarDate(year: 2026, month: 7, day: 14)
    let entries = [Data([1]), Data([2])].map { DayEntry(body: "", calendarDate: date, drawingData: $0) }
    for entry in entries { context.insert(entry) }
    try context.save()
    context.insert(DayEntry(body: "Other day", calendarDate: CalendarDate(year: 2026, month: 7, day: 15)))
    #expect(!DayEntry.mergeSelectedDuplicates(entries, in: context, commit: commit(failing: 2)))
    #expect(!context.hasChanges)
    let stored = try ModelContext(container).fetch(FetchDescriptor<DayEntry>())
    #expect(stored.filter { $0.body == "Other day" }.count == 1)
    #expect(Set(stored.compactMap(\.drawingData)) == [Data([1]), Data([2])])

    let rows = try DayEntry.records(on: date, in: context)
    #expect(DayEntry.mergeSelectedDuplicates(rows, in: context))
    #expect(try DayEntry.records(on: date, in: ModelContext(container)).map(\.doodleCount) == [2])
  }

  @Test func marginsAndWeekdayOffsets() {
    #expect(CalendarGridHelper.leadingEmptySlots(for: 2026, startOfWeek: "sunday") == 4)
    #expect(CalendarGridHelper.leadingEmptySlots(for: 2026, startOfWeek: "monday") == 3)
    let items = AppDataProvider(selectedYear: 2026).itemsInYear
    let widths: [(CGFloat, CGFloat)] = [(402, 40), (820, 150)]
    for (width, padding) in widths {
      let pitch = (width - 2 * padding - 6) / 6
      func hit(_ x: CGFloat) -> String? {
        CalendarGridHelper.itemId(at: CGPoint(x: x, y: pitch + 3), containerWidth: width,
          horizontalPadding: padding, columns: 7, year: 2026, items: items)
      }
      #expect(hit(4) == nil)
      #expect(hit(width - 4) == nil)
      #expect(hit(padding + 3) != nil)
      #expect(hit(width - padding - 3) == items[13 - CalendarGridHelper.leadingEmptySlots(for: 2026)].id)
    }
  }

  @Test func tutorialNoonResolvesToTheMidnightRow() throws {
    let mock = MockDataStore(initialYear: 2026)
    let day = try #require(mock.itemsInYear.first)
    mock.selectDate(day.date.addingTimeInterval(43200))
    let selected = try #require(mock.selectedDateItem)
    #expect(selected.id == day.id)
    #expect(mock.gridRow(for: selected.id) == 0)
  }

  @Test func rowMountingIncludesThreeRowsOnEitherSide() {
    func mounts(_ y: CGFloat) -> Bool {
      CalendarGridHelper.isRowNearViewport(
        CGRect(x: 0, y: y, width: 100, height: 100), rowHeight: 6, spacing: 44)
    }
    #expect(mounts(-250))
    #expect(!mounts(-251))
    #expect(mounts(156))
    #expect(!mounts(157))
  }

  @Test func widgetRefreshRepairsMirrorsAndRemovesObsoleteSlots() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let entry = DayEntry(body: "Test", createdAt: Date(), drawingData: Data([1]))
    let slot = directory.appendingPathComponent(entry.dateString + "-0.dat")
    let legacy = directory.appendingPathComponent(entry.dateString + ".dat")
    let extra = directory.appendingPathComponent(entry.dateString + "-1.dat")
    _ = entry.appendDoodle(drawingData: Data([2]), thumbnail20: nil, thumbnail200: nil)
    let original = WidgetHelper.EntrySnapshot(entry)
    try WidgetHelper.syncDrawingFiles([original], in: directory)
    let old = Date(timeIntervalSince1970: 100)
    try FileManager.default.setAttributes([.modificationDate: old], ofItemAtPath: slot.path)
    try FileManager.default.removeItem(at: legacy)
    try WidgetHelper.syncDrawingFiles([original], in: directory)
    #expect(try slot.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate == old)
    #expect(try Data(contentsOf: legacy) == Data([1]))
    #expect(try Data(contentsOf: extra) == Data([2]))
    entry.drawingData = Data([3])
    entry.extraDoodlesData = nil
    try WidgetHelper.syncDrawingFiles([WidgetHelper.EntrySnapshot(entry)], in: directory)
    #expect(try Data(contentsOf: slot) == Data([3]))
    #expect(try Data(contentsOf: legacy) == Data([3]))
    #expect(!FileManager.default.fileExists(atPath: extra.path))
    try WidgetHelper.syncDrawingFiles([], in: directory)
    #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
  }

  @Test func duplicatesRemainSeparateWhenSomeDrawingDataCannotBeMerged() throws {
    let container = try makeContainer()
    let context = ModelContext(container)
    let date = CalendarDate(year: 2026, month: 1, day: 1)
    let entries = (0...DayEntry.maxDoodlesPerDay).map {
      DayEntry(body: "", calendarDate: date, drawingData: Data([UInt8($0)]))
    }
    for entry in entries { context.insert(entry) }
    try context.save()
    DayEntry.mergeSelectedDuplicates(entries, in: context)
    let saved = try context.fetch(FetchDescriptor<DayEntry>())
    #expect(saved.count == entries.count)
    #expect(Set(saved.compactMap(\.drawingData)) == Set(entries.compactMap(\.drawingData)))
    let unknown = DayEntry(body: "Note", calendarDate: date)
    unknown.extraDoodlesData = Data([0xff])
    context.insert(unknown)
    try context.save()
    try DayEntry.NoteDraft(date: date.displayDate, entry: unknown, initialText: "Note").save("", in: context)
    #expect(unknown.body.isEmpty)
    #expect(unknown.modelContext === context)
    #expect(!DayEntry.canMerge([unknown, entries[0]]))
  }

  @Test func duplicateDrawingsHaveDistinctCarouselIdentities() throws {
    let container = try makeContainer()
    let context = ModelContext(container)
    let date = CalendarDate(year: 2026, month: 2, day: 1)
    let first = DayEntry(body: "Keep", calendarDate: date, drawingData: Data([1]))
    let second = DayEntry(body: "", calendarDate: date, drawingData: Data([2]))
    context.insert(first)
    context.insert(second)
    try context.save()
    let primaryID = first.doodles.first?.id
    DayEntry.mergeSelectedDuplicates([second, first], in: context)
    #expect(first.doodles.first?.id == primaryID)
    #expect(Set(first.doodles.map(\.id)).count == 2)
    #expect(first.entryForSharingDoodle(at: 1).drawingData == Data([2]))
    _ = first.appendDoodle(drawingData: Data([1]), thumbnail20: nil, thumbnail200: nil)
    let extra = DayEntry(body: "", calendarDate: date, drawingData: Data([3]))
    #expect(!DayEntry.canMerge([first, extra]))
  }

  @Test func thumbnailsReuseOnlyIdenticalImages() async throws {
    let cache = DrawingThumbnailCache()
    func png(_ color: UIColor) throws -> Data {
      try #require(UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).image { context in
        color.setFill()
        context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
      }.pngData())
    }
    let data = try png(.red)
    let image = try #require(cache.image(for: data))
    #expect(cache.image(for: data) === image)
    #expect(try cache.image(for: png(.blue)) !== image)
    #expect(cache.image(for: Data([0xff])) == nil)
    try await Task.sleep(for: .milliseconds(300))
    #expect(cache.image(for: data) === image, "A small picture is never enlarged")
  }

  @Test func aLargeThumbnailIsReplacedByOneAtTheSizeTheCalendarNeeds() async throws {
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    let saved = UIGraphicsImageRenderer(size: CGSize(width: 600, height: 600), format: format).pngData { context in
      context.fill(CGRect(x: 0, y: 0, width: 300, height: 600))
    }
    let cache = DrawingThumbnailCache()
    #expect(cache.image(for: saved)?.cgImage?.width == 600)
    for _ in 0..<50 where cache.image(for: saved)?.cgImage?.width == 600 {
      try await Task.sleep(for: .milliseconds(100))
    }
    let small = try #require(cache.image(for: saved)?.cgImage)
    #expect(small.width == 216)
    #expect(try small.pixel(atX: 50, y: 100)[3] == 255)
    #expect(try small.pixel(atX: 170, y: 100)[3] == 0, "The calendar colors everything that is not clear")
  }

  @Test func jumpingToAnEditedRowUsesTheCurrentDrawing() async throws {
    let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
    let window = UIWindow(windowScene: scene)
    let provider = AppDataProvider(selectedYear: 2025)
    let items = provider.itemsInYear
    let offset = CalendarGridHelper.leadingEmptySlots(for: 2025)
    let first = items[6 * 7 + 3 - offset]
    let distant = items[40 * 7 + 3 - offset]
    let entry = DayEntry(body: "", createdAt: first.date, drawingData: drawing)
    entry.drawingThumbnail200 = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 40)).pngData { context in
      UIColor.black.setFill()
      context.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
    }
    let distantEntry = DayEntry(body: "", createdAt: distant.date, drawingData: drawing)
    distantEntry.drawingThumbnail200 = Data([0xff])
    var reader: ScrollViewProxy?
    let root = ScrollViewReader { proxy in
      ScrollView {
        YearGridView(
          year: 2025, dotsSpacing: 46, horizontalPadding: 42,
          items: items, entries: [entry, distantEntry],
          highlightedItemId: nil, selectedItemId: nil, isInMoveMode: false, moveSourceDateString: nil)
      }
      .frame(width: 402, height: 320)
      .background(Color.white)
      .environment(\.colorScheme, .light)
      .onAppear { reader = proxy }
    }
    .ignoresSafeArea()
    let host = UIHostingController(rootView: root)
    window.rootViewController = host
    window.isHidden = false
    defer { window.isHidden = true }
    window.layoutIfNeeded()
    try await Task.sleep(for: .milliseconds(200))
    let proxy = try #require(reader)

    /// Scroll to the day and return its ink once the drawing has stopped changing.
    func centerInk(_ item: DateItem) async throws -> Int {
      provider.selectDate(item.date)
      let row = try #require(provider.gridRow(for: item.id))
      proxy.scrollTo(row, anchor: .center)
      var samples: [Int] = []
      for _ in 0..<50 {
        try await Task.sleep(for: .milliseconds(100))
        samples = try samples.suffix(3) + [visibleInk()]
        if samples.count == 4, samples[0] > 0, Set(samples).count == 1 { break }
      }
      return try #require(samples.last)
    }

    func visibleInk() throws -> Int {
      let format = UIGraphicsImageRendererFormat()
      format.scale = 1
      let result = UIGraphicsImageRenderer(size: window.bounds.size, format: format).image { _ in
        window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
      }
      let center = CGRect(x: window.bounds.midX - 20, y: window.bounds.midY - 20, width: 40, height: 40)
      let image = try #require(result.cgImage?.cropping(to: center))
      var pixels = [UInt8](repeating: 255, count: 1600)
      try pixels.withUnsafeMutableBytes { buffer in
        let canvas = try #require(CGContext(
          data: buffer.baseAddress, width: 40, height: 40, bitsPerComponent: 8,
          bytesPerRow: 40, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
        canvas.draw(image, in: CGRect(x: 0, y: 0, width: 40, height: 40))
      }
      return pixels.filter { $0 < 245 }.count
    }

    let original = try await centerInk(first)
    #expect(original > 1200)
    let fallback = try await centerInk(distant)
    #expect(fallback >= 35 && fallback < 200, "fallback \(fallback), original \(original)")
    entry.updateDoodle(at: 0, drawingData: drawing, thumbnail20: nil, thumbnail200: nil)
    let edited = try await centerInk(first)
    #expect(edited >= 35 && edited < 200, "edited \(edited)")
    #expect(provider.selectedDateItem?.id == first.id)
  }
}

extension CalendarGridTests {
  @Test(arguments: [false, true])
  func importedSlotDuringOpenCanvas(draw: Bool) throws {
    let container = try makeContainer()
    let context = ModelContext(container)
    let date = CalendarDate(year: 2026, month: 7, day: 14)
    let a = DayEntry(body: "Draft", calendarDate: date, drawingData: Data([1]))
    context.insert(a)
    try context.save()
    let slot = DayEntry.DrawingSlot(date: date, entry: a, index: a.doodleCount)
    let b = DayEntry(body: "", calendarDate: date, drawingData: Data([2]))
    context.insert(b)
    try context.save()

    let matches = [a, b]
    let pending = DayEntry.duplicatesToMerge(matches, editing: true)
    #expect(!DayEntry.mergeSelectedDuplicates(pending, in: context))
    let saved = try slot.save(draw ? Data([3]) : nil, in: context)
    #expect((saved != nil) == draw)
    #expect(try ModelContext(container).fetchCount(FetchDescriptor<DayEntry>()) == 2)

    let ready = DayEntry.duplicatesToMerge(matches, editing: false)
    #expect(DayEntry.mergeSelectedDuplicates(ready, in: context))
    let records = try ModelContext(container).fetch(FetchDescriptor<DayEntry>())
    #expect(records.count == 1)
    #expect(records.first?.body == "Draft")
    let bytes = records.flatMap(\.doodles).map(\.drawingData)
    let expected: [UInt8] = draw ? [1, 3, 2] : [1, 2]
    #expect(bytes == expected.map { Data([$0]) })
  }

  @Test(arguments: ["Draft", "", "Changed", "Imported"])
  func importedNoteDuringOpenPopup(text: String) throws {
    let container = try makeContainer()
    let context = ModelContext(container)
    let date = CalendarDate(year: 2026, month: 7, day: 14)
    let a = DayEntry(body: "Draft", calendarDate: date, drawingData: drawing)
    context.insert(a)
    try context.save()
    let draft = DayEntry.NoteDraft(date: date.displayDate, entry: a, initialText: a.body)
    let b = DayEntry(body: "Imported", calendarDate: date)
    context.insert(b)
    try context.save()

    let matches = [b, a]
    let pending = DayEntry.duplicatesToMerge(matches, editing: true)
    #expect(!DayEntry.mergeSelectedDuplicates(pending, in: context))
    let changed = try draft.save(text, in: context)
    #expect(changed == (text != "Draft"))
    #expect(try ModelContext(container).fetchCount(FetchDescriptor<DayEntry>()) == 2)

    let ready = DayEntry.duplicatesToMerge(matches, editing: false)
    #expect(DayEntry.mergeSelectedDuplicates(ready, in: context))
    let records = try ModelContext(container).fetch(FetchDescriptor<DayEntry>())
    #expect(records.count == 1)
    #expect(records.first?.body == (["", "Imported"].contains(text) ? "Imported" : text + "\n\n---\n\nImported"))
    #expect(records.first?.drawingData == drawing)
  }

  @Test func pendingMoveAndCanvasDoNotRetargetAHigherRankedImport() throws {
    let container = try makeContainer()
    let context = ModelContext(container)
    let date = CalendarDate(year: 2026, month: 1, day: 4)
    let source = DayEntry(body: "", calendarDate: date, drawingData: Data([1]))
    context.insert(source)
    try context.save()
    let slot = DayEntry.DrawingSlot(date: date, entry: source, index: 0)
    #expect(try slot.moveSource(in: context) === source)
    let imported = DayEntry(body: "Imported", calendarDate: date, drawingData: Data([2]))
    context.insert(imported)
    try context.save()
    #expect(try slot.moveSource(in: context) == nil)
    let saved = try #require(try slot.save(Data([3]), in: context))
    #expect(DayEntry.mergeSelectedDuplicates([source, imported], in: context))
    #expect(try !saved.applyThumbnails(Data([1]), Data([2]), in: context))
    let entries = try ModelContext(container).fetch(FetchDescriptor<DayEntry>())
    #expect(entries.flatMap(\.doodles).map(\.drawingData) == [Data([2]), Data([3])])
  }

  @Test func staleSlotAndNoteEditsPreserveNewerValuesOnTheSameRecord() throws {
    let container = try makeContainer()
    let context = ModelContext(container)
    let date = CalendarDate(year: 2026, month: 1, day: 4)
    let entry = DayEntry(body: "Draft", calendarDate: date, drawingData: Data([1]))
    context.insert(entry)
    try context.save()
    let draft = DayEntry.NoteDraft(date: date.displayDate, entry: entry, initialText: entry.body)
    let slot = DayEntry.DrawingSlot(date: date, entry: entry, index: 0)
    let blank = DayEntry.DrawingSlot(date: date, entry: entry, index: 1)
    let saved = try #require(try slot.save(Data([3]), in: context))
    #expect(try saved.applyThumbnails(Data([4]), Data([5]), in: context))
    entry.body = "Imported"
    entry.updateDoodle(at: 0, drawingData: Data([6]), thumbnail20: nil, thumbnail200: nil)
    _ = entry.appendDoodle(drawingData: Data([7]), thumbnail20: nil, thumbnail200: nil)
    try context.save()

    #expect(try !draft.save("", in: context))
    #expect(try !draft.save("Draft", in: context))
    #expect(try saved.moveSource(in: context) == nil)
    #expect(try !saved.applyThumbnails(Data([8]), Data([9]), in: context))
    #expect(try blank.save(nil, in: context) == nil)
    #expect(try saved.save(nil, in: context) == nil)
    _ = try blank.save(Data([10]), in: context)
    _ = try draft.save("Local", in: context)
    let edited = try context.fetch(FetchDescriptor<DayEntry>())
    #expect(DayEntry.mergeSelectedDuplicates(edited, in: context))

    let records = try ModelContext(container).fetch(FetchDescriptor<DayEntry>())
    #expect(records.count == 1)
    #expect(records.first?.body == "Imported\n\n---\n\nLocal")
    #expect(records.first?.drawingThumbnail200 == nil)
    #expect(records.flatMap(\.doodles).map(\.drawingData) == [Data([6]), Data([7]), Data([10])])
  }

  @Test func malformedExtrasSurviveEditsAndOldCarouselIDsAreDistinct() throws {
    let entry = DayEntry(body: "", calendarDate: .today())
    let unknown = Data([0xff])
    entry.extraDoodlesData = unknown
    #expect(!entry.isEmpty)
    #expect(!entry.canAddDoodle)
    entry.drawingData = Data([1])
    entry.removeDoodle(at: 0)
    entry.updateDoodle(at: 0, drawingData: Data([2]), thumbnail20: nil, thumbnail200: nil)
    #expect(!entry.appendDoodle(drawingData: Data([3]), thumbnail20: nil, thumbnail200: nil))
    #expect(entry.extraDoodlesData == unknown)
    #expect(entry.drawingData == Data([1]))
    let original = try #require(entry.doodles.first)
    entry.extraDoodlesData = try JSONEncoder().encode([Doodle(id: original.id, drawingData: Data([2]))])
    let ids = entry.doodles.map(\.id)
    #expect(Set(ids).count == 2)
    #expect(ids == entry.doodles.map(\.id))
  }

  @Test(arguments: [false, true])
  func heldDaysAndWidgetFilesReflectEachDrawingBeforeTheNextRunLoop(withPhoto: Bool) async throws {
    typealias Slot = DayEntry.DrawingSlot
    let fixture = DoodlePhotoTests()
    let store = try fixture.store()
    let main = store.mainContext
    let today = fixture.day
    let next: CalendarDate = "2026-12-23"
    let a = DayEntry(body: "first", calendarDate: today)
    let b = DayEntry(body: "second", calendarDate: next)
    main.insert(a)
    main.insert(b)
    try main.save()
    let calendar = try main.fetch(FetchDescriptor<DayEntry>())
    let folder = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }

    func check(_ first: [Data], _ second: [Data]) throws {
      let days = DayEntry.entriesByDate(calendar)
      let snapshots = days.values.map(WidgetHelper.EntrySnapshot.init)
      _ = try WidgetHelper.saveWidgetData(entries: snapshots, moodsByDate: [:], to: defaults, drawingsIn: folder,
        pictures: WidgetPictureWriter(container: store, directory: folder.appending(path: "pictures")), while: { true })
      let metadata = try #require(defaults.data(forKey: "widgetEntries"))
      let rows = try #require(try JSONSerialization.jsonObject(with: metadata) as? [[String: Any]])
      #expect(rows.compactMap { $0["drawingCount"] as? Int } == [first.count, second.count])
      for (date, expected) in [(today, first), (next, second)] {
        let selected = try #require(DayEntry.preferredEntry(for: date.displayDate, in: calendar))
        #expect(selected.doodles.map(\.drawingData) == expected)
        #expect(days[date.dateString]?.drawingData == expected.first)
        for index in 0..<DayEntry.maxDoodlesPerDay {
          let file = folder.appendingPathComponent("\(date.dateString)-\(index).dat")
          let bytes = try? Data(contentsOf: file)
          #expect(bytes == (expected.indices.contains(index) ? expected[index] : nil))
        }
      }
    }

    func draw(_ day: CalendarDate, on entry: DayEntry, index: Int, count: Int) throws -> Slot {
      let slot = Slot(date: day, entry: entry, index: index)
      let jpeg = withPhoto && slot.data == nil ? try DoodlePhotoJPEG(square: fixture.square(12)) : nil
      let saved = try #require(try slot.save(
        paths: Array(repeating: fixture.line, count: count),
        photo: withPhoto ? slot.photo ?? fixture.kept : nil, newImage: jpeg, in: store))
      #expect(saved.matches(entry))
      #expect((saved.photo != nil) == withPhoto)
      return saved
    }

    let original = try draw(today, on: a, index: 0, count: 1)
    try check([#require(original.data)], [])
    let edited = try draw(today, on: a, index: 0, count: 2)
    let primary = try #require(edited.data)
    try check([primary], [])
    let extra = try draw(today, on: a, index: 1, count: 3)
    let moving = try #require(extra.data)
    try check([primary, moving], [])
    let first = try #require(try draw(next, on: b, index: 0, count: 4).data)
    let second = try #require(try draw(next, on: b, index: 1, count: 5).data)
    try check([primary, moving], [first, second])
    let thumbnails = await DrawingThumbnailGenerator.shared.generateThumbnails(from: moving)
    let small = try #require(thumbnails.0)
    let large = try #require(thumbnails.1)
    #expect(try edited.applyThumbnails(small, large, in: main))
    #expect(a.drawingThumbnail20 == small && a.drawingThumbnail200 == large)
    #expect(try extra.applyThumbnails(small, large, in: main))
    let source = try #require(try extra.moveSource(in: main))
    let doodle = source.doodles[extra.index]
    #expect(doodle.thumbnail20 == small && doodle.thumbnail200 == large)
    #expect(b.appendDoodle(drawingData: moving, thumbnail20: doodle.thumbnail20, thumbnail200: doodle.thumbnail200))
    source.removeDoodle(at: extra.index)
    try main.save()
    try check([primary], [first, second, moving])
    try Slot(date: next, entry: b, index: 0).deleteDoodle(in: store)
    try check([primary], [second, moving])
    try edited.deleteDoodle(in: store)
    try check([], [second, moving])
    #expect(b.doodles.last?.thumbnail200 == large)
    #expect(try fixture.photos(store).count == (withPhoto ? 2 : 0))
  }
}
