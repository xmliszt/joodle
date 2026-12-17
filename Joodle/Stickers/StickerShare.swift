import SwiftUI

final class StickerShare: Identifiable {
  let url: URL

  init(_ sticker: SavedSticker, from collection: StickerCollection) throws {
    let data = try Data(contentsOf: collection.url(for: sticker))
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    url = folder.appending(path: "Joodle.png")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    do {
      try data.write(to: url, options: .atomic)
    } catch {
      try? FileManager.default.removeItem(at: folder)
      throw error
    }
  }

  deinit {
    try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
  }
}

struct StickerShareSheet: UIViewControllerRepresentable {
  let share: StickerShare
  let completion: (Error?) -> Void

  func makeUIViewController(context: Context) -> UIActivityViewController {
    let controller = UIActivityViewController(activityItems: [share.url], applicationActivities: nil)
    controller.completionWithItemsHandler = { [share, completion] _, _, _, error in
      withExtendedLifetime(share) { completion(error) }
    }
    return controller
  }

  func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
