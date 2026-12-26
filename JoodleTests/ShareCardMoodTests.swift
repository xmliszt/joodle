//
//  ShareCardMoodTests.swift
//  JoodleTests
//

import SwiftUI
import Testing

@testable import Joodle

@MainActor
struct ShareCardMoodTests {
  /// A Monday.
  private let day = CalendarDate(year: 2026, month: 3, day: 9)

  @Test(arguments: [.weekMoodDoodles, .monthMoodDoodles, .yearMoodDoodles] as [ShareCardStyle], [ColorScheme.light, .dark])
  func aDoodleTakesItsDaysMoodColor(style: ShareCardStyle, colorScheme: ColorScheme) throws {
    // More pixels than a dot has.
    #expect(try awfulPixelCount(in: card(style, colorScheme: colorScheme), colorScheme: colorScheme) > 400)
  }

  @Test(arguments: [.weekMoodFaces, .monthMoodFaces, .yearMoodFaces] as [ShareCardStyle])
  func aFaceReplacesItsDaysDoodle(style: ShareCardStyle) throws {
    #expect(try 5..<400 ~= awfulPixelCount(in: card(style)))
  }

  @Test func aPreviewDoodleTakesItsDaysMoodColor() async throws {
    let renderer = ImageRenderer(content: cell(.coloredDoodles, moodsByDate: [day.dateString: .awful], entry: try entry))
    var count = 0
    // A preview doodle starts blurred and sharpens as it appears.
    for _ in 0..<50 {
      count = try awfulPixelCount(in: #require(renderer.cgImage))
      if count > 400 { break }
      try await Task.sleep(for: .milliseconds(50))
    }
    #expect(count > 400)
  }

  @Test(arguments: [.weekMoodDoodles, .monthMoodDoodles, .yearMoodDoodles] as [ShareCardStyle])
  func aDayWithOnlyAMoodGetsADotInItsColor(style: ShareCardStyle) throws {
    #expect(try 50..<400 ~= awfulPixelCount(in: card(style, hasDrawing: false)))
  }

  @Test func aWeekOrMonthDayWithNothingToShowIsAnEmptySlot() throws {
    #expect(try isBlank(image(of: cell(.faces, moodsByDate: [:]))))
  }

  @Test func aYearWithNothingToShowIsBlank() throws {
    let card = try card(.yearMoodDoodles, moodsByDate: [:], hasDrawing: false)
    // Inside the card, below the header and above the watermark.
    let days = CGRect(
      x: card.width / 10, y: card.height / 5, width: card.width * 4 / 5, height: card.height * 3 / 5)
    #expect(try isBlank(#require(card.cropping(to: days))))
  }

  /// The day's doodle: lines close enough to fill a square, so that even the Year card has pixels of the full color.
  private var entry: DayEntry {
    get throws {
      let square = DoodlePathData(points: (0..<50).flatMap { [CGPoint(x: 70, y: 70 + $0 * 4), CGPoint(x: 270, y: 70 + $0 * 4)] })
      return DayEntry(body: "", calendarDate: day, drawingData: try JSONEncoder().encode([square]))
    }
  }

  /// Render the exported card, by default with a doodle and the mood `.awful` on `day`.
  private func card(
    _ style: ShareCardStyle, moodsByDate: [String: Mood]? = nil, hasDrawing: Bool = true, colorScheme: ColorScheme = .light
  ) throws -> CGImage {
    let moods = style.moods(from: moodsByDate ?? [day.dateString: .awful], today: day.dateString)
    let entries = hasDrawing ? [try entry] : []
    let renderer = ShareCardRenderer.shared
    let card = if style.isWeekStyle {
      renderer.renderWeekGridCard(
        style: style, year: 2026, weekStartDate: day.displayDate, startOfWeek: "monday", entries: entries,
        moods: moods, colorScheme: colorScheme)
    } else if style.isMonthStyle {
      renderer.renderMonthGridCard(
        style: style, year: 2026, month: 3, startOfWeek: "monday", entries: entries, moods: moods,
        colorScheme: colorScheme)
    } else {
      renderer.renderYearGridCard(
        style: style, year: 2026, percentage: nil, entries: entries.map(ShareCardDayEntry.init(from:)), moods: moods,
        colorScheme: colorScheme)
    }
    return try #require(card?.cgImage)
  }

  private func cell(
    _ display: WidgetMoodDisplay, moodsByDate: [String: Mood], entry: DayEntry? = nil
  ) -> some View {
    ShareCardMoodCell(
      moods: WidgetMoods(display: display, moodsByDate: moodsByDate, today: day.dateString), date: day.displayDate,
      entry: entry, highResDrawing: nil, size: 100, scale: 1
    )
    .frame(width: 100, height: 100)
    .background(.white)
    .environment(\.colorScheme, .light)
  }

  private func image(of view: some View) throws -> CGImage {
    try #require(ImageRenderer(content: view).cgImage)
  }

  private func awfulPixelCount(in image: CGImage, colorScheme: ColorScheme = .light) throws -> Int {
    try pixelCount(of: colorScheme == .dark ? [0xF0, 0x5E, 0x6F] : [0xB0, 0x12, 0x3F], in: image)
  }

  private func isBlank(_ image: CGImage) throws -> Bool {
    try pixelCount(of: [0xFF, 0xFF, 0xFF], in: image) == image.width * image.height
  }

  /// Count the pixels that match `rgb` within 3 levels a channel.
  private func pixelCount(of rgb: [Int], in image: CGImage) throws -> Int {
    let colorSpace = try #require(CGColorSpace(name: CGColorSpace.sRGB))
    let context = try #require(CGContext(
      data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4,
      space: colorSpace,
      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
    context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    let bytes = try #require(context.data).assumingMemoryBound(to: UInt8.self)
    return (0..<image.width * image.height).count { pixel in
      (0..<3).allSatisfy { abs(Int(bytes[pixel * 4 + $0]) - rgb[$0]) <= 3 }
    }
  }
}
