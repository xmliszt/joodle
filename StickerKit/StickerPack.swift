import CryptoKit
import ImageIO
import Messages

struct StickerPack {
  enum Status {
    case empty, loaded, partial, failed
  }

  struct Revision: Hashable {
    let modified: Date
    let digest: SHA256.Digest
  }

  private struct CachedSticker {
    let revision: Revision
    let sticker: MSSticker
    let animated: Bool
  }

  private var cache: [String: CachedSticker] = [:]
  private(set) var savedStickers: [SavedSticker] = []
  private(set) var stickers: [MSSticker] = []
  private(set) var status: Status = .failed

  func modifiedDate(for sticker: SavedSticker) -> Date? {
    revision(for: sticker)?.modified
  }

  func revision(for sticker: SavedSticker) -> Revision? {
    cache[sticker.filename]?.revision
  }

  func isAnimated(_ sticker: SavedSticker) -> Bool {
    cache[sticker.filename]?.animated == true
  }

  static func read(_ file: StickerFile, at url: URL, data: Data? = nil) -> (sticker: MSSticker, animated: Bool)? {
    let source = if let data {
      CGImageSourceCreateWithData(data as CFData, nil)
    } else {
      CGImageSourceCreateWithURL(url as CFURL, nil)
    }
    guard let source, CGImageSourceGetStatus(source) == .statusComplete,
      CGImageSourceCreateImageAtIndex(source, 0, nil) != nil,
      let sticker = try? MSSticker(contentsOfFileURL: url, localizedDescription: file.sticker.label)
    else { return nil }
    return (sticker, CGImageSourceGetCount(source) > 1)
  }

  @concurrent
  func refreshed(from collection: StickerCollection) async throws -> StickerPack {
    let listing = try collection.listing()
    var result = StickerPack()
    for file in listing.files {
      try Task.checkCancellation()
      let name = file.sticker.filename
      let url = collection.url(for: file.sticker)
      guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { continue }
      let revision = Revision(modified: file.modified, digest: SHA256.hash(data: data))
      let item: CachedSticker
      if let existing = cache[name], existing.revision == revision {
        item = existing
      } else {
        guard let loaded = Self.read(file, at: url, data: data) else { continue }
        item = CachedSticker(revision: revision, sticker: loaded.sticker, animated: loaded.animated)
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
