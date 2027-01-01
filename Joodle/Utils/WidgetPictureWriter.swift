import Foundation
import ImageIO
import SwiftData
import UniformTypeIdentifiers

/// Keeps one picture file for every kept photo the widgets can show.
struct WidgetPictureWriter {
  let container: ModelContainer
  let directory: URL
  private let photoIDs: Set<String>

  init(container: ModelContainer, directory: URL) throws {
    self.container = container
    self.directory = directory
    var descriptor = FetchDescriptor<DoodlePhoto>()
    descriptor.propertiesToFetch = [\.photoID]
    photoIDs = Set(try ModelContext(container).fetch(descriptor).compactMap(\.photoID))
  }

  struct Result {
    /// The pictures of the current doodles, also those still to be written.
    var names = Set<String>()
    var changed = false
  }

  /// Write the missing pictures, the latest days first. The widgets show the lines of a photo that cannot be drawn.
  /// - Parameters:
  ///   - limit: How many pictures to draw at most.
  ///   - canContinue: Asked before each picture.
  func write(
    _ entries: [WidgetHelper.EntrySnapshot], today: String, limit: Int = .max, while canContinue: () -> Bool = { true }
  ) -> Result {
    var result = Result()

    guard canContinue() else { return result }
    try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    // The pictures can be drawn again, so they do not belong in a device backup.
    try? (directory as NSURL).setResourceValue(true, forKey: .isExcludedFromBackupKey)
    guard !photoIDs.isEmpty else { return result }
    let singles = WidgetPicture.singleDays(entries.filter(\.hasDrawing).map(\.dateString), today: today)
    var drawn = 0
    for entry in entries.sorted(by: { $0.dateString > $1.dateString }) {
      for drawing in entry.drawings {
        guard canContinue() else { return result }
        guard let picture = PhotoDrawing(drawing), photoIDs.contains(picture.photoID.uuidString) else { continue }
        for size in WidgetPicture.allCases where size == .cell || singles.contains(entry.dateString) {
          let name = size.name(for: drawing)
          let file = directory.appending(path: name)
          result.names.insert(name)
          if drawn < limit, (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0 == 0 {
            guard canContinue() else { return result }
            drawn += 1
            if autoreleasepool(invoking: { write(picture, pixels: size.rawValue, to: file, while: canContinue) }) {
              result.changed = true
            }
          }
        }
      }
    }
    return result
  }

  /// Remove the pictures that no current doodle shows.
  /// - Returns: Whether a file was removed.
  func removeAll(except names: Set<String>, while hasTime: () -> Bool) throws -> Bool {
    guard hasTime() else { throw CancellationError() }
    let obsolete = try FileManager.default.contentsOfDirectory(atPath: directory.path).filter { !names.contains($0) }
    for name in obsolete {
      guard hasTime() else { throw CancellationError() }
      try FileManager.default.removeItem(at: directory.appending(path: name))
    }
    return !obsolete.isEmpty
  }

  private func write(_ picture: PhotoDrawing, pixels: Int, to file: URL, while hasTime: () -> Bool) -> Bool {
    // A context keeps every photo it has read in memory.
    let context = ModelContext(container)
    let bytes = NSMutableData()
    guard let photo = try? DoodlePhoto.resolve(picture.drawing, in: context),
          let image = picture.render(jpeg: photo.imageData, pixels: pixels, cornerRadius: 0, outlining: nil),
          let destination = CGImageDestinationCreateWithData(bytes, UTType.jpeg.identifier as CFString, 1, nil)
    else { return false }
    CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
    guard CGImageDestinationFinalize(destination), hasTime() else { return false }
    do {
      try (bytes as Data).write(to: file, options: .atomic)
      return true
    } catch {
      NSLog("Widget picture could not be written: %@", error.localizedDescription)
      return false
    }
  }
}
