//
//  MoodFilmStripTests.swift
//  JoodleTests
//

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

extension DoodlePhotoTests {
  @MainActor @Test func windingTheFilmKeepsThePhotoStillAndOutOfTheMoodShader() async throws {
    let store = try store()
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let data = try #require(try first(store, photo: PhotoLink(role: .kept, ink: .black)).data)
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
    // The photo's corner, where the film shows.
    #expect(try host.image().pixel(atX: 115, y: 78)[0] > 100)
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
    let data = try #require(try first(store, photo: PhotoLink(role: .kept, ink: .black)).data)
    let strip = MoodFilmStrip(
      doodle: Doodle(drawingData: data), reel: FilmReel(mood: nil), path: FilmPath(sheetWidth: 352),
      showsDoodle: false, tilt: .zero)
      .frame(width: 352, height: FilmGauge.stage)
      .modifier(PhotoSourcesReader(cache: PhotoThumbnailCache(directory: folder)))
      .modelContainer(store)
    let host = try HostedView(strip, size: CGSize(width: 352, height: FilmGauge.stage))
    defer { host.close() }
    try await Task.sleep(for: .seconds(1))
    #expect(try host.image().pixel(atX: 176, y: 100)[0] > 100)
  }
}
