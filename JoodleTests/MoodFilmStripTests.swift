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
