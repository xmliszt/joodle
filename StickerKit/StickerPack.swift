import ImageIO
import Messages

struct StickerPack {
  enum Status {
    case empty, loaded, partial, failed
  }

  struct CachedSticker {
    let modified: Date
    let sticker: MSSticker
    let animated: Bool
  }

  private var cache: [String: CachedSticker] = [:]
  private(set) var savedStickers: [SavedSticker] = []
  private(set) var stickers: [MSSticker] = []
  private(set) var status: Status = .failed

  func modifiedDate(for sticker: SavedSticker) -> Date? {
    cache[sticker.filename]?.modified
  }

  func isAnimated(_ sticker: SavedSticker) -> Bool {
    cache[sticker.filename]?.animated == true
  }

  static func read(_ file: StickerFile, at url: URL) -> CachedSticker? {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
      CGImageSourceGetStatus(source) == .statusComplete,
      CGImageSourceCreateImageAtIndex(source, 0, nil) != nil,
      let sticker = try? MSSticker(contentsOfFileURL: url, localizedDescription: file.sticker.label)
    else { return nil }
    return CachedSticker(modified: file.modified, sticker: sticker, animated: CGImageSourceGetCount(source) > 1)
  }

  @concurrent
  func refreshed(from collection: StickerCollection) async throws -> StickerPack {
    let listing = try collection.listing()
    var result = StickerPack()
    for file in listing.files {
      try Task.checkCancellation()
      let name = file.sticker.filename
      let url = collection.url(for: file.sticker)
      let item: CachedSticker
      if let existing = cache[name], existing.modified == file.modified {
        item = existing
      } else {
        guard let loaded = Self.read(file, at: url) else { continue }
        item = loaded
      }
      result.cache[name] = item
      result.savedStickers.append(file.sticker)
      result.stickers.append(item.sticker)
    }
    if listing.incomplete || result.stickers.count < listing.files.count {
      result.status = result.stickers.isEmpty ? .failed : .partial
    } else {
      result.status = result.stickers.isEmpty ? .empty : .loaded
    }
    return result
  }
}
