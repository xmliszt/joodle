import Foundation

enum StickerFinish: String, CaseIterable {
  case original, outline, comic, puffy, shiny

  var title: String {
    switch self {
    case .original: String(localized: "Original")
    case .outline: String(localized: "Outline")
    case .comic: String(localized: "Comic")
    case .puffy: String(localized: "Puffy")
    case .shiny: String(localized: "Shiny")
    }
  }

  var label: String { String(localized: "Joodle sticker · \(title)") }
}

struct SavedSticker: Identifiable {
  let id: UUID
  let finish: StickerFinish

  init(finish: StickerFinish) {
    id = UUID()
    self.finish = finish
  }

  init?(url: URL) {
    let stem = url.deletingPathExtension()
    guard url.pathExtension == "png",
      let id = UUID(uuidString: stem.deletingPathExtension().lastPathComponent),
      let finish = StickerFinish(rawValue: stem.pathExtension)
    else { return nil }
    self.id = id
    self.finish = finish
  }

  var filename: String { "\(id.uuidString).\(finish.rawValue).png" }
}

struct StickerCollection {
  let directory: URL

  init(container: URL? = FileManager.default.containerURL(
    forSecurityApplicationGroupIdentifier: "group.dev.liyuxuan.joodle.stickers"
  )) throws {
    guard let container else { throw CocoaError(.fileNoSuchFile) }
    directory = container.appending(path: "Stickers", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  }

  func url(for sticker: SavedSticker) -> URL {
    directory.appending(path: sticker.filename)
  }

  func stickers() throws -> [SavedSticker] {
    let files = try FileManager.default.contentsOfDirectory(
      at: directory, includingPropertiesForKeys: [.creationDateKey, .isRegularFileKey],
      options: .skipsHiddenFiles
    )
    return files.compactMap { url -> (SavedSticker, Date)? in
      guard let sticker = SavedSticker(url: url), sticker.filename == url.lastPathComponent,
        let values = try? url.resourceValues(forKeys: [.creationDateKey, .isRegularFileKey]),
        values.isRegularFile == true
      else { return nil }
      return (sticker, values.creationDate ?? .distantPast)
    }.sorted { $0.1 > $1.1 }.map(\.0)
  }
}
