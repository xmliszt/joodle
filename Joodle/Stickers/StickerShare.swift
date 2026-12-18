import SwiftUI

final class StickerShare: NSObject, Identifiable, UIActivityItemSource {
  private static let session = UUID().uuidString
  private static let filename = "Joodle.png"
  private enum State {
    case presenting, requested, finished
  }

  private var state = State.presenting
  let stickerID: UUID
  let url: URL

  init(_ sticker: SavedSticker, from collection: StickerCollection,
    temporaryDirectory: URL = FileManager.default.temporaryDirectory) throws {
    stickerID = sticker.id
    let data = try Data(contentsOf: collection.url(for: sticker))
    let root = temporaryDirectory.appending(path: "JoodleStickerShares", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    guard try root.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false
    else { throw CocoaError(.fileWriteNoPermission) }
    Self.pruneAbandonedShares(in: root)
    let folder = root.appending(path: "\(Self.session).\(UUID().uuidString)", directoryHint: .isDirectory)
    url = folder.appending(path: Self.filename)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    do {
      try data.write(to: url, options: .atomic)
    } catch {
      Self.removeAttachment(at: url)
      throw error
    }
  }

  func activityViewControllerPlaceholderItem(_ activityViewController: UIActivityViewController) -> Any {
    url
  }

  func activityViewController(_ activityViewController: UIActivityViewController,
    itemForActivityType activityType: UIActivity.ActivityType?) -> Any? {
    guard state != .finished else { return nil }
    if activityType != nil { state = .requested }
    return url
  }

  func activityController(completion: @escaping (Error?) -> Void) -> UIActivityViewController {
    let controller = UIActivityViewController(activityItems: [self], applicationActivities: nil)
    controller.completionWithItemsHandler = { [self] _, _, _, error in
      finish()
      completion(error)
    }
    return controller
  }

  func dismissIfUnused() {
    if state == .presenting { finish() }
  }

  func finish() {
    guard state != .finished else { return }
    state = .finished
    Self.removeAttachment(at: url)
  }

  deinit {
    if state != .finished { Self.removeAttachment(at: url) }
  }

  private nonisolated static func removeAttachment(at url: URL) {
    unlink(url.path)
    rmdir(url.deletingLastPathComponent().path)
  }

  private static func pruneAbandonedShares(in root: URL) {
    let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey]
    guard let folders = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: Array(keys))
    else { return }
    let cutoff = Date.now.addingTimeInterval(-24 * 60 * 60)
    for folder in folders {
      let parts = folder.lastPathComponent.components(separatedBy: ".")
      guard parts.count == 2, parts[0] != session, parts.allSatisfy({ UUID(uuidString: $0) != nil }),
        let directory = try? folder.resourceValues(forKeys: keys),
        directory.isDirectory == true, directory.isSymbolicLink == false
      else { continue }
      let file = folder.appending(path: filename)
      guard let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey]),
        values.isRegularFile == true, let modified = values.contentModificationDate, modified < cutoff
      else { continue }
      removeAttachment(at: file)
    }
  }
}

struct StickerShareSheet: UIViewControllerRepresentable {
  let share: StickerShare
  let completion: (Error?) -> Void

  func makeUIViewController(context: Context) -> UIActivityViewController {
    share.activityController(completion: completion)
  }

  func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
