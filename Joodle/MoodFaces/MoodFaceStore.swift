//
//  MoodFaceStore.swift
//  Joodle
//
//  Keeps the Mood Faces tool's takes in one file of its own, apart from the
//  journal, iCloud, widgets and stickers.
//

import Foundation
import Observation

@MainActor
@Observable
final class MoodFaceStore {
  private(set) var document = MoodFaceDocument()
  var errorMessage: String?
  /// Where an unreadable file was kept. Stays set when later saves succeed.
  private(set) var unreadableFileMessage: String?

  private let fileURL: URL
  private var hasLoaded = false

  init(directory: URL = .applicationSupportDirectory.appending(path: "MoodFaces")) {
    fileURL = directory.appending(path: "mood-faces.json")
  }

  /// Read the saved takes, once. Call it when the tool appears: SwiftUI can
  /// build a store long before it is shown.
  func load() {
    guard !hasLoaded else { return }
    hasLoaded = true
    guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
    do {
      document = try MoodFaceDocument(data: Data(contentsOf: fileURL))
      document.removeEmptyTakes()
    } catch {
      // Move the unreadable file aside so the next save cannot overwrite it.
      let kept = fileURL.deletingLastPathComponent().appending(path: "unreadable-\(UUID().uuidString).json")
      try? FileManager.default.moveItem(at: fileURL, to: kept)
      unreadableFileMessage = "The saved faces could not be read. They were kept as \(kept.lastPathComponent)."
    }
  }

  func update(_ change: (inout MoodFaceDocument) -> Void) {
    change(&document)
    do {
      try FileManager.default.createDirectory(
        at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
      try document.encoded().write(to: fileURL, options: .atomic)
      errorMessage = nil
    } catch {
      errorMessage = "Not saved: \(error.localizedDescription)"
    }
  }

  /// Write the export to a temporary file for the share sheet.
  func exportFile() throws -> URL {
    let url = URL.temporaryDirectory.appending(path: "joodle-mood-faces.json")
    try document.encoded().write(to: url, options: .atomic)
    return url
  }

  func importFile(at url: URL) throws -> (added: Int, identical: Int) {
    let isScoped = url.startAccessingSecurityScopedResource()
    defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
    let imported = try MoodFaceDocument(data: Data(contentsOf: url))
    var result = (added: 0, identical: 0)
    update { result = $0.merge(imported) }
    return result
  }
}
