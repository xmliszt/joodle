import UIKit

extension StickerCollection {
  func add(_ image: UIImage, finish: StickerFinish) throws -> SavedSticker {
    guard let png = image.pngData(), png.count < 500_000,
      let pixels = image.cgImage, pixels.width == StickerRenderer.side, pixels.height == StickerRenderer.side
    else { throw CocoaError(.fileWriteUnknown) }
    let sticker = SavedSticker(finish: finish)
    try png.write(to: url(for: sticker), options: .atomic)
    return sticker
  }

  func remove(_ sticker: SavedSticker) throws {
    try FileManager.default.removeItem(at: url(for: sticker))
  }
}
