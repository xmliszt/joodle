//
//  MoodFaceDocument.swift
//  Joodle
//
//  The internal Mood Faces tool's data. The saved file and the exported file
//  share this format.
//

import SwiftUI

enum MoodFace: String, Codable, CaseIterable, Identifiable {
  case awful, low, okay, good, great

  var id: Self { self }
  var name: String { rawValue.capitalized }

  var color: Color {
    let (light, dark): (UInt32, UInt32) =
      switch self {
      case .awful: (0xB0123F, 0xF05E6F)
      case .low: (0x6236B0, 0x8770F9)
      case .okay: (0x2F86D6, 0x7DBDF7)
      case .good: (0x1E9A78, 0x61EBCA)
      case .great: (0xD07A00, 0xF7B03F)
      }
    return Color(
      uiColor: UIColor { traits in
        let hex = traits.userInterfaceStyle == .dark ? dark : light
        return UIColor(
          red: CGFloat(hex >> 16 & 0xFF) / 255,
          green: CGFloat(hex >> 8 & 0xFF) / 255,
          blue: CGFloat(hex & 0xFF) / 255,
          alpha: 1)
      })
  }
}

struct MoodFaceTake: Codable, Equatable, Identifiable {
  var id = UUID()
  let mood: MoodFace
  var isChosen = false
  var strokes: [PathData]

  /// The strokes as the bytes a `Doodle` stores.
  var doodle: Doodle {
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    // Encoding finite points cannot fail.
    return Doodle(id: id, drawingData: (try? encoder.encode(strokes)) ?? Data())
  }
}

struct MoodFaceDocument: Codable, Equatable {
  static let currentFormatVersion = 1

  var formatVersion = currentFormatVersion
  var appVersion = AppEnvironment.appVersion
  var appBuild = AppEnvironment.buildNumber
  /// Side of the square space the stroke points are in.
  var canvasSize = CANVAS_SIZE
  var strokeWidth = DRAWING_LINE_WIDTH
  var takes: [MoodFaceTake] = []

  init() {}

  init(data: Data) throws {
    self = try JSONDecoder().decode(Self.self, from: data)
    guard formatVersion == Self.currentFormatVersion else { throw MoodFaceError.formatVersion(formatVersion) }
    guard canvasSize == CANVAS_SIZE else { throw MoodFaceError.canvasSize(canvasSize) }
    guard takes.allSatisfy({ $0.strokes.allSatisfy { !$0.points.isEmpty } }) else {
      throw MoodFaceError.strokeWithoutPoints
    }
  }

  func encoded() throws -> Data {
    var document = self
    document.appVersion = AppEnvironment.appVersion
    document.appBuild = AppEnvironment.buildNumber
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    return try encoder.encode(document)
  }

  func takes(for mood: MoodFace) -> [MoodFaceTake] {
    takes.filter { $0.mood == mood }
  }

  func chosenTake(for mood: MoodFace) -> MoodFaceTake? {
    takes.first { $0.mood == mood && $0.isChosen }
  }

  /// Store `strokes` in the take with `id`, adding the take on its first
  /// stroke. The first take of a mood becomes the chosen one.
  mutating func setStrokes(_ strokes: [PathData], id: UUID, mood: MoodFace) {
    if let index = takes.firstIndex(where: { $0.id == id }) {
      takes[index].strokes = strokes
    } else if !strokes.isEmpty {
      takes.append(MoodFaceTake(id: id, mood: mood, isChosen: chosenTake(for: mood) == nil, strokes: strokes))
    }
  }

  /// Add a copy of the take with `id` under `copyID`. If the original
  /// was chosen, the copy is chosen in its place, so the preview shows its edits.
  mutating func copyTake(id: UUID, as copyID: UUID) {
    guard let index = takes.firstIndex(where: { $0.id == id }) else { return }
    var copy = takes[index]
    copy.id = copyID
    takes[index].isChosen = false
    takes.append(copy)
  }

  /// Remove a copy made by `copyTake`, giving its choice back to the original.
  mutating func removeCopy(id: UUID, of originalID: UUID) {
    let wasChosen = takes.contains { $0.id == id && $0.isChosen }
    takes.removeAll { $0.id == id }
    if wasChosen, let original = takes.first(where: { $0.id == originalID }) { choose(original) }
    chooseMissing()
  }

  mutating func choose(_ take: MoodFaceTake) {
    for index in takes.indices where takes[index].mood == take.mood {
      takes[index].isChosen = takes[index].id == take.id
    }
  }

  mutating func remove(id: UUID) {
    takes.removeAll { $0.id == id }
    chooseMissing()
  }

  mutating func removeEmptyTakes() {
    takes.removeAll { $0.strokes.isEmpty }
    chooseMissing()
  }

  /// Add the takes of `other` whose strokes are not already here. Takes already
  /// here are never changed, nor is a choice already made.
  mutating func merge(_ other: MoodFaceDocument) -> (added: Int, identical: Int) {
    var counts = (added: 0, identical: 0)
    for var take in other.takes where !take.strokes.isEmpty {
      if takes(for: take.mood).contains(where: { $0.strokes == take.strokes }) {
        counts.identical += 1
        continue
      }
      if takes.contains(where: { $0.id == take.id }) { take.id = UUID() }
      take.isChosen = take.isChosen && chosenTake(for: take.mood) == nil
      takes.append(take)
      counts.added += 1
    }
    chooseMissing()
    return counts
  }

  /// Choose the latest take of every mood that has takes but no choice.
  private mutating func chooseMissing() {
    for mood in MoodFace.allCases where chosenTake(for: mood) == nil {
      if let latest = takes(for: mood).last { choose(latest) }
    }
  }
}

enum MoodFaceError: LocalizedError {
  case formatVersion(Int)
  case canvasSize(CGFloat)
  case strokeWithoutPoints

  var errorDescription: String? {
    switch self {
    case .formatVersion(let version): "This file uses format version \(version), which this build cannot read."
    case .canvasSize(let size): "This file was drawn on a \(size.formatted()) pt canvas. This build uses \(CANVAS_SIZE.formatted()) pt."
    case .strokeWithoutPoints: "This file has a stroke without points."
    }
  }
}
