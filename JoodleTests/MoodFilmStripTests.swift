//
//  MoodFilmStripTests.swift
//  JoodleTests
//

import SwiftData
import SwiftUI
import Testing

@testable import Joodle

@MainActor
struct MoodFilmStripTests {
  @Test func theDoodleStaysOffTheFilmUntilItIsShown() throws {
    #expect(try film(over: .great, showsDoodle: false) == film(over: .awful, showsDoodle: false))
    #expect(try film(over: .great, showsDoodle: true) != film(over: .awful, showsDoodle: true))
  }

  /// The film over a doodle that has the strokes of `face`.
  private func film(over face: Mood, showsDoodle: Bool) throws -> Data {
    let doodle = try Doodle(drawingData: #require(MoodFace.drawingData(for: face)))
    let path = FilmPath(sheetWidth: 393)
    let strip = MoodFilmStrip(
      doodle: doodle, reel: FilmReel(mood: nil), path: path, showsDoodle: showsDoodle, tilt: .zero
    )
    .frame(width: 393, height: FilmGauge.stage * path.scale)
    return try #require(ImageRenderer(content: strip).uiImage?.pngData())
  }
}

@Observable
private final class Popup {
  var showsDoodle = false
}

private struct PopupFilm: View {
  let doodle: Doodle
  let popup: Popup

  var body: some View {
    MoodFilmStrip(
      doodle: doodle, reel: FilmReel(mood: nil), path: FilmPath(sheetWidth: 352),
      showsDoodle: popup.showsDoodle, tilt: .zero)
  }
}

extension DoodlePhotoTests {
  @MainActor @Test func windingTheFilmKeepsThePhotoStillAndTheDoodleOutOfTheMoodShader() async throws {
    let store = try store()
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let data = try #require(try first(store, photo: PhotoLink(role: .kept)).data)
    let reel = FilmReel(mood: nil)
    let strip = MoodFilmStrip(
      doodle: Doodle(drawingData: data), reel: reel, path: FilmPath(sheetWidth: 352),
      showsDoodle: true, tilt: .zero)
      .frame(width: 352, height: FilmGauge.stage)
      .modifier(PhotoSourcesReader(cache: PhotoThumbnailCache(directory: folder)))
      .modelContainer(store)
    let host = try HostedView(strip, size: CGSize(width: 352, height: FilmGauge.stage))
    defer { host.close() }
    try await Task.sleep(for: .seconds(1))
    // The line starts here, outside the photo's rounded corner. The line would be darker than the film.
    #expect(try host.image(scale: 3).pixel(atX: 346, y: 235)[0] > 200)
    reel.hold()
    for travel in [0.0, 0.5, 1.0] {
      reel.pull(by: travel)
      try await Task.sleep(for: .milliseconds(100))
      let image = try host.image()
      for x in [136, 216] {
        #expect(try image.pixel(atX: x, y: 100).prefix(3).allSatisfy { $0 < 15 })
        #expect(try image.pixel(atX: x, y: 178).prefix(3).allSatisfy { $0 > 240 })
      }
    }
  }

  @MainActor @Test func thePhotoStaysOffTheFilmUntilItIsShown() async throws {
    let store = try store()
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let data = try #require(try first(store, photo: PhotoLink(role: .kept)).data)
    let popup = Popup()
    let strip = PopupFilm(doodle: Doodle(drawingData: data), popup: popup)
      .frame(width: 352, height: FilmGauge.stage)
      .modifier(PhotoSourcesReader(cache: PhotoThumbnailCache(directory: folder)))
      .modelContainer(store)
    let host = try HostedView(strip, size: CGSize(width: 352, height: FilmGauge.stage))
    defer { host.close() }
    try await Task.sleep(for: .seconds(1))
    #expect(try host.image().pixel(atX: 176, y: 100)[0] > 100)
    popup.showsDoodle = true
    try await Task.sleep(for: .milliseconds(400))
    #expect(try host.image().pixel(atX: 176, y: 100)[0] < 15)
  }

  @MainActor @Test func theLinesOnThePhotoTakeTheColorOfTheFrameBelow() async throws {
    let store = try store()
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let band = stride(from: 100.0, through: 140, by: 4).map { y in
      PathData(points: [CGPoint(x: 40, y: y), CGPoint(x: 300, y: y)])
    }
    let link = PhotoLink(role: .kept)
    let data = try drawing(link, lines: band)
    let context = ModelContext(store)
    context.insert(DayEntry(body: "", calendarDate: day, drawingData: data))
    context.insert(DoodlePhoto(
      photoID: link.photoID, imageData: try DoodlePhotoJPEG(square: square(120)).data, createdAt: .now, role: "kept"))
    try context.save()
    let reel = FilmReel(mood: nil)
    let strip = MoodFilmStrip(
      doodle: Doodle(drawingData: data), reel: reel, path: FilmPath(sheetWidth: 352), showsDoodle: true, tilt: .zero)
      .frame(width: 352, height: FilmGauge.stage)
      .modifier(PhotoSourcesReader(cache: PhotoThumbnailCache(directory: folder)))
      .modelContainer(store)
      .environment(\.colorScheme, .dark)
    let host = try HostedView(strip, size: CGSize(width: 352, height: FilmGauge.stage))
    defer { host.close() }
    try await Task.sleep(for: .seconds(1))
    let gray = Mood.color(of: nil).lightBytes, next = Mood.color(of: Mood.frames[1]).lightBytes
    let first = try host.image()
    #expect(try first.pixel(atX: 136, y: 121).prefix(3) == gray[...] && first.pixel(atX: 216, y: 121).prefix(3) == gray[...])
    // The black photo shows next to the end of the lines.
    #expect(try first.pixel(atX: 122, y: 121)[0] < 15 && first.pixel(atX: 230, y: 121)[0] < 15)
    reel.hold()
    reel.pull(by: 0.5)
    try await Task.sleep(for: .milliseconds(100))
    let between = try host.image()
    #expect(try between.pixel(atX: 136, y: 121).prefix(3) == gray[...])
    #expect(try between.pixel(atX: 216, y: 121).prefix(3) == next[...])
  }
}
