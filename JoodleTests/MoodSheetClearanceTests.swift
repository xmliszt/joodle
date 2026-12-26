//
//  MoodSheetClearanceTests.swift
//  JoodleTests
//

import SwiftData
import SwiftUI
import Testing

@testable import Joodle

@MainActor
@Suite(.serialized)
struct MoodSheetClearanceTests {
  private static let reach = DayRise.side / 2

  @Test(arguments: [
    (dayY: 100, lift: 0),
    (dayY: 339 + reach, lift: 2 * reach + 47),
  ] as [(dayY: CGFloat, lift: CGFloat)])
  func aDayMovesOnlyAsFarAsTheSheetNeeds(dayY: CGFloat, lift: CGFloat) {
    let sheet = CGRect(x: 8, y: 300, width: 386, height: 400)
    #expect(MoodSheetClearance.lift(of: CGPoint(x: 200, y: dayY), above: sheet, panelBottom: 340) == lift)
  }

  @Test(arguments: [
    (dayX: 50 - reach, moves: false), (dayX: 51 - reach, moves: true),
    (dayX: 249 + reach, moves: true), (dayX: 250 + reach, moves: false),
  ] as [(dayX: CGFloat, moves: Bool)])
  func aDayMovesOnlyIfItsSquareIsAboveTheSheet(dayX: CGFloat, moves: Bool) {
    let sheet = CGRect(x: 50, y: 300, width: 200, height: 400)
    #expect((MoodSheetClearance.lift(of: CGPoint(x: dayX, y: 350), above: sheet, panelBottom: 400) > 0) == moves)
  }

  /// A calendar scrolled to its start or end, away from the window's corner, with its last day selected.
  private func calendar(scrolledTo anchor: UnitPoint, under sheet: SheetPlace) throws -> HostedView {
    let provider = AppDataProvider(selectedYear: 2025)
    provider.selectDate(try #require(provider.itemsInYear.last).date)
    return try HostedView(
      CalendarUnderSheet(provider: provider, anchor: anchor, sheet: sheet), size: CalendarUnderSheet.size)
  }

  @Test func theCalendarMovesClearOfTheSheetAndBackWhenItCloses() async throws {
    let sheet = SheetPlace()
    let host = try calendar(scrolledTo: .bottom, under: sheet)
    defer { host.close() }
    let dayX = CalendarUnderSheet.inset.width + (CalendarUnderSheet.size.width - CalendarUnderSheet.inset.width) / 2

    /// Return the bottom of the square's outline, the lowest dark point beside the column's dots.
    func outlineBottom() async throws -> CGFloat {
      try await Task.sleep(for: .milliseconds(600))
      let image = try host.image()
      return CGFloat(try #require(
        (0..<Int(CalendarUnderSheet.size.height)).last { try image.pixel(atX: Int(dayX) + 14, y: $0)[0] < 128 }))
    }

    let closed = try await outlineBottom()
    sheet.frame = CGRect(x: 0, y: closed - 40, width: CalendarUnderSheet.size.width, height: 400)
    #expect(abs(try await outlineBottom() - (closed - 40 - MoodSheetClearance.gap)) <= 1)
    sheet.frame = CGRect(x: 0, y: closed - 40, width: dayX - Self.reach - 1, height: 400)
    #expect(try await outlineBottom() == closed, "The sheet ends beside the day")
    sheet.frame = nil
    #expect(try await outlineBottom() == closed)
  }

  @Test func theCalendarStaysWhileTheSelectedDayIsScrolledBelowIt() async throws {
    let sheet = SheetPlace()
    let host = try calendar(scrolledTo: .top, under: sheet)
    defer { host.close() }
    try await Task.sleep(for: .milliseconds(1000))
    let closed = try host.image().dataProvider?.data
    sheet.frame = CGRect(x: 0, y: 300, width: CalendarUnderSheet.size.width, height: 400)
    try await Task.sleep(for: .milliseconds(300))
    #expect(try host.image().dataProvider?.data == closed)
  }

  @Test func theSheetReportsThePlaceWhereItIsDrawnUntilItCloses() async throws {
    let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
    let size = scene.screen.bounds.size
    let sheet = SheetPlace()
    let host = try HostedView(ReportingSheet(sheet: sheet).safeAreaPadding(.bottom, 50), size: size)
    defer { host.close() }
    try await Task.sleep(for: .milliseconds(900))
    let image = try host.image()
    // The sheet is blue, its shadow is not.
    let top = try #require(try (0..<Int(size.height)).first {
      let pixel = try image.pixel(atX: Int(size.width / 2) - 60, y: $0)
      return Int(pixel[2]) > Int(pixel[0]) + 15
    })
    let frame = try #require(sheet.frame)
    #expect(abs(frame.minY - CGFloat(top)) <= 2)
    #expect(abs(frame.midX - size.width / 2) <= 1)
    sheet.day = nil
    try await Task.sleep(for: .milliseconds(300))
    #expect(sheet.frame == nil)
  }
}

@Observable
private final class SheetPlace {
  var frame: CGRect?
  var day: CalendarDate? = .today()
}

private struct CalendarUnderSheet: View {
  static let size = CGSize(width: 360, height: 480)
  static let inset = CGSize(width: 40, height: 60)

  let provider: AppDataProvider
  let anchor: UnitPoint
  let sheet: SheetPlace

  var body: some View {
    GeometryReader { geometry in
      ScrollView {
        JoodleGridInteractionView(
          dataProvider: provider, entries: [], geometry: geometry, isScrubbing: .constant(false),
          highlightedId: nil, callbacks: GridInteractionCallbacks())
      }
      .defaultScrollAnchor(anchor)
    }
    .padding(.leading, Self.inset.width)
    .padding(.top, Self.inset.height)
    .frame(width: Self.size.width, height: Self.size.height)
    .environment(\.moodSheetFrame, sheet.frame)
  }
}

/// The mood sheet over a view that passes on the place it is told.
private struct ReportingSheet: View {
  @Bindable var sheet: SheetPlace

  var body: some View {
    Reader(sheet: sheet)
      .moodSheet(day: $sheet.day, doodle: nil)
      .modelContainer(for: [DayEntry.self, DayMood.self], inMemory: true)
  }

  private struct Reader: View {
    let sheet: SheetPlace
    @Environment(\.moodSheetFrame) private var frame

    var body: some View {
      Color.white.onChange(of: frame, initial: true) { sheet.frame = frame }
    }
  }
}
