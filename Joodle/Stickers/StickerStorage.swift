import UIKit

extension Notification.Name {
  static let stickerCollectionDidChange = Notification.Name("stickerCollectionDidChange")
}

extension SavedSticker {
  fileprivate var strokeCountKey: String { "stickerStrokeCount.\(id.uuidString)" }

  func strokeCount(in preferences: UserDefaults = .standard) -> Int? {
    guard let count = preferences.object(forKey: strokeCountKey) as? Int, count > 0 else { return nil }
    return count
  }
}

extension StickerCollection {
  private static let lastNumberKey = "lastIssuedStickerNumber"

  @MainActor
  func add(_ image: UIImage, finish: StickerFinish, strokeCount: Int? = nil,
           preferences: UserDefaults = .standard) throws -> SavedSticker {
    guard let png = image.pngData(),
      let pixels = image.cgImage, pixels.width == StickerRenderer.side, pixels.height == StickerRenderer.side
    else { throw CocoaError(.fileWriteUnknown) }
    return try add(png: png, finish: finish, strokeCount: strokeCount, preferences: preferences)
  }

  @MainActor
  func add(_ animation: StickerAnimation, preferences: UserDefaults = .standard) throws -> SavedSticker {
    try add(png: animation.png, finish: animation.finish, strokeCount: animation.strokeCount, preferences: preferences)
  }

  @MainActor
  private func add(png: Data, finish: StickerFinish, strokeCount: Int?, preferences: UserDefaults) throws -> SavedSticker {
    guard png.count < 500_000 else { throw CocoaError(.fileWriteUnknown) }
    let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
    let lastNumber = names.reduce(preferences.integer(forKey: Self.lastNumberKey)) { highest, name in
      max(highest, SavedSticker(url: directory.appending(path: name))?.number ?? 0)
    }
    guard lastNumber < Int.max else { throw CocoaError(.fileWriteUnknown) }
    let sticker = SavedSticker(finish: finish, number: lastNumber + 1)
    try png.write(to: url(for: sticker), options: .atomic)
    if let strokeCount, strokeCount > 0 { preferences.set(strokeCount, forKey: sticker.strokeCountKey) }
    preferences.set(lastNumber + 1, forKey: Self.lastNumberKey)
    NotificationCenter.default.post(name: .stickerCollectionDidChange, object: directory)
    return sticker
  }

  @MainActor
  func remove(_ sticker: SavedSticker, preferences: UserDefaults = .standard) throws {
    let file = url(for: sticker)
    if let number = sticker.number, number > preferences.integer(forKey: Self.lastNumberKey) {
      preferences.set(number, forKey: Self.lastNumberKey)
    }
    do {
      let values = try file.resourceValues(forKeys: [.isRegularFileKey])
      guard values.isRegularFile == true else { throw CocoaError(.fileWriteUnknown) }
      try FileManager.default.removeItem(at: file)
    } catch let error as CocoaError {
      guard error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile else { throw error }
    }
    preferences.removeObject(forKey: sticker.strokeCountKey)
    NotificationCenter.default.post(name: .stickerCollectionDidChange, object: directory)
  }
}
