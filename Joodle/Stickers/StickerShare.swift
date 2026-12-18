import AVFoundation
import OSLog
import SwiftUI
import UniformTypeIdentifiers

final class StickerShare: NSObject, Identifiable, UIActivityItemSource {
  private static let logger = Logger(subsystem: "dev.liyuxuan.joodle", category: "StickerShare")

  static func logFailure(_ status: CVReturn, at stage: StaticString) {
    logger.error("stage=\(stage.description, privacy: .public) domain=CoreVideo code=\(status)")
  }

  static func logFailure(_ error: Error, at stage: StaticString) {
    func domainLabel(_ domain: String?) -> String {
      switch domain {
      case AVFoundationErrorDomain: "AVFoundation"
      case NSOSStatusErrorDomain: "OSStatus"
      case NSCocoaErrorDomain: "Cocoa"
      case NSPOSIXErrorDomain: "POSIX"
      case nil: "none"
      default: "other"
      }
    }
    let failure = error as NSError
    let cause = failure.userInfo[NSUnderlyingErrorKey] as? NSError
    logger.error("""
      stage=\(stage.description, privacy: .public) domain=\(domainLabel(failure.domain), privacy: .public) code=\(failure.code) \
      underlyingDomain=\(domainLabel(cause?.domain), privacy: .public) underlying=\(cause?.code ?? 0)
      """)
  }

  private static let session = UUID().uuidString
  private static let png = "Joodle.png"
  private static let video = "Joodle.mp4"
  private enum State {
    case presenting, requested, finished
  }

  private var state = State.presenting
  let stickerID: UUID
  let url: URL

  static func prepare(_ sticker: SavedSticker, from collection: StickerCollection, animated: Bool,
    temporaryDirectory: URL = FileManager.default.temporaryDirectory,
    didAppend: @Sendable (CVPixelBuffer) -> Void = { _ in }) async throws -> StickerShare {
    try Task.checkCancellation()
    guard animated else { return try StickerShare(sticker, from: collection, temporaryDirectory: temporaryDirectory) }
    let data = try Data(contentsOf: collection.url(for: sticker))
    let share = try StickerShare(sticker, filename: video, temporaryDirectory: temporaryDirectory)
    do {
      try await StickerMovie.write(data, to: share.url, didAppend: didAppend)
      return share
    } catch {
      share.finish()
      throw error
    }
  }

  convenience init(_ sticker: SavedSticker, from collection: StickerCollection,
    temporaryDirectory: URL = FileManager.default.temporaryDirectory) throws {
    let data = try Data(contentsOf: collection.url(for: sticker))
    try self.init(sticker, filename: Self.png, temporaryDirectory: temporaryDirectory)
    try data.write(to: url, options: .atomic)
  }

  private init(_ sticker: SavedSticker, filename: String, temporaryDirectory: URL) throws {
    stickerID = sticker.id
    let root = temporaryDirectory.appending(path: "JoodleStickerShares", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    guard try root.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false
    else { throw CocoaError(.fileWriteNoPermission) }
    Self.pruneAbandonedShares(in: root)
    let folder = root.appending(path: "\(Self.session).\(UUID().uuidString)", directoryHint: .isDirectory)
    url = folder.appending(path: filename)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
  }

  func activityViewController(_ activityViewController: UIActivityViewController,
    dataTypeIdentifierForActivityType activityType: UIActivity.ActivityType?) -> String {
    url.lastPathComponent == Self.video ? UTType.mpeg4Movie.identifier : UTType.png.identifier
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
      if let error { Self.logFailure(error, at: "activity") }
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
      for filename in [png, video] {
        let file = folder.appending(path: filename)
        guard let values = try? file.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey]),
          values.isRegularFile == true, let modified = values.contentModificationDate, modified < cutoff
        else { continue }
        removeAttachment(at: file)
      }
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
