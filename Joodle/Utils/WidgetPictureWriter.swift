import Foundation
import ImageIO
import SwiftData
import UniformTypeIdentifiers

/// Keeps one picture file for every kept photo the widgets can show.
struct WidgetPictureWriter {
  let container: ModelContainer
  let directory: URL

  struct Result {
    /// The pictures of the current doodles.
    var names = Set<String>()
    var changed = false
  }

  /// Write the missing pictures. The widgets show the lines of a photo that cannot be drawn.
  /// - Returns: `nil` when the photos cannot be looked up.
  func write(_ entries: [WidgetHelper.EntrySnapshot], today: String) -> Result? {
    var result = Result()
    let context = ModelContext(container)
    guard let photos = try? photoIDs(in: context) else { return nil }

    try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    let singles = WidgetPicture.singleDays(entries.filter(\.hasDrawing).map(\.dateString), today: today)
    for entry in entries {
      for drawing in entry.drawings {
        guard let picture = PhotoDrawing(drawing), photos.contains(picture.photoID.uuidString) else { continue }
        for size in WidgetPicture.allCases where size == .cell || singles.contains(entry.dateString) {
          let name = size.name(for: drawing)
          let file = directory.appending(path: name)
          if !FileManager.default.fileExists(atPath: file.path) {
            guard autoreleasepool(invoking: { write(picture, pixels: size.rawValue, to: file, in: context) })
            else { continue }
            result.changed = true
          }
          result.names.insert(name)
        }
      }
    }
    return result
  }

  /// Remove the pictures that no current doodle shows.
  /// - Returns: Whether a file was removed.
  func removeAll(except names: Set<String>) throws -> Bool {
    let obsolete = try FileManager.default.contentsOfDirectory(atPath: directory.path).filter { !names.contains($0) }
    for name in obsolete {
      try FileManager.default.removeItem(at: directory.appending(path: name))
    }
    return !obsolete.isEmpty
  }

  private func photoIDs(in context: ModelContext) throws -> Set<String> {
    let kept = PhotoLink.Role.kept.rawValue
    var descriptor = FetchDescriptor<DoodlePhoto>(predicate: #Predicate { $0.role == kept })
    descriptor.propertiesToFetch = [\.photoID]
    return Set(try context.fetch(descriptor).compactMap(\.photoID))
  }

  private func write(_ picture: PhotoDrawing, pixels: Int, to file: URL, in context: ModelContext) -> Bool {
    let bytes = NSMutableData()
    guard let photo = try? DoodlePhoto.resolve(picture.drawing, in: context),
          let image = picture.render(jpeg: photo.imageData, pixels: pixels, cornerRadius: 0),
          let destination = CGImageDestinationCreateWithData(bytes, UTType.jpeg.identifier as CFString, 1, nil)
    else { return false }
    CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.8] as CFDictionary)
    guard CGImageDestinationFinalize(destination) else { return false }
    do {
      try (bytes as Data).write(to: file, options: .atomic)
      return true
    } catch {
      NSLog("Widget picture could not be written: %@", error.localizedDescription)
      return false
    }
  }
}
