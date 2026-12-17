import UIKit

extension StickerCollection {
  func add(_ image: UIImage, finish: StickerFinish) throws -> SavedSticker {
    guard let png = image.pngData(), png.count < 500_000,
      let pixels = image.cgImage, pixels.width == StickerRenderer.side, pixels.height == StickerRenderer.side
    else { throw CocoaError(.fileWriteUnknown) }
    let lastNumber = try stickers().compactMap(\.number).max() ?? 0
    guard lastNumber < Int.max else { throw CocoaError(.fileWriteUnknown) }
    let sticker = SavedSticker(finish: finish, number: lastNumber + 1)
    try png.write(to: url(for: sticker), options: .atomic)
    return sticker
  }

  func remove(_ sticker: SavedSticker) throws {
    let file = url(for: sticker)
    do {
      let values = try file.resourceValues(forKeys: [.isRegularFileKey])
      guard values.isRegularFile == true else { throw CocoaError(.fileWriteUnknown) }
      try FileManager.default.removeItem(at: file)
    } catch let error as CocoaError where error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile {
      return
    }
  }
}
