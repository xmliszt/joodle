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

  let number: Int?

  init(finish: StickerFinish, number: Int) {
    self.number = number
    id = UUID()
    self.finish = finish
  }

  init?(url: URL) {
    let parts = url.lastPathComponent.components(separatedBy: ".")
    guard parts.count == 3 || parts.count == 4, parts.last == "png",
      let id = UUID(uuidString: parts[0]), let finish = StickerFinish(rawValue: parts[parts.count - 2])
    else { return nil }
    self.id = id
    self.finish = finish
    number = parts.count == 4 ? Int(parts[1]) : nil
    guard filename == url.lastPathComponent else { return nil }
  }

  var filename: String {
    let suffix = number.map { ".\($0)" } ?? ""
    return "\(id.uuidString)\(suffix).\(finish.rawValue).png"
  }

  var label: String {
    let identifier = number?.formatted() ?? String(id.uuidString.prefix(8))
    return String(localized: "Joodle sticker \(identifier) · \(finish.title)")
  }
}

struct StickerFile {
  let sticker: SavedSticker
  let created: Date
  let modified: Date

  static let keys: Set<URLResourceKey> = [.creationDateKey, .contentModificationDateKey, .isRegularFileKey, .isHiddenKey]

  init?(_ sticker: SavedSticker, at url: URL) {
    guard let values = try? url.resourceValues(forKeys: Self.keys),
      values.isRegularFile == true, values.isHidden != true,
      let created = values.creationDate, let modified = values.contentModificationDate
    else { return nil }
    self.sticker = sticker
    self.created = created
    self.modified = modified
  }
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
    try listing().files.map(\.sticker)
  }

  func listing() throws -> (files: [StickerFile], incomplete: Bool) {
    let urls = try FileManager.default.contentsOfDirectory(
      at: directory, includingPropertiesForKeys: Array(StickerFile.keys), options: .skipsHiddenFiles
    )
    let files = urls.compactMap { url in
      SavedSticker(url: url).flatMap { StickerFile($0, at: url) }
    }
    return (files.sorted { $0.created > $1.created }, files.count != urls.count)
  }
}
