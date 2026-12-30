import CryptoKit
import Foundation
import ImageIO
import SwiftData
import UniformTypeIdentifiers

struct PhotoThumbnail: Equatable {
  typealias Sources = [String: PersistentIdentifier]

  struct Result {
    let request: PhotoThumbnail
    let image: CGImage

    func image(for current: PhotoThumbnail) -> CGImage? {
      current == request ? image : nil
    }
  }

  enum Size: Equatable {
    case calendar(Int)
    case card(Int)

    var pixels: Int {
      switch self {
      case .calendar(let pixels), .card(let pixels): pixels
      }
    }

    var radius: CGFloat {
      switch self {
      case .calendar(let pixels): CGFloat(pixels) / 5
      case .card: 0
      }
    }
  }

  let picture: PhotoDrawing
  let source: PersistentIdentifier
  let size: Size

  init?(_ drawing: Data, sources: Sources, size: Size) {
    guard let picture = PhotoDrawing(drawing),
          let source = sources[picture.photoID.uuidString] else { return nil }
    self.picture = picture
    self.source = source
    self.size = size
  }

  // Restoring a backup can reuse a photo ID and the same lines in a new row.
  var fileName: String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    var hash = SHA256()
    hash.update(data: (try? encoder.encode(source)) ?? Data())
    hash.update(data: picture.drawing)
    let digest = hash.finalize().map { String(format: "%02x", $0) }.joined()
    return "\(picture.photoID)-\(digest)-\(size.pixels)-\(size.radius).png"
  }
}

actor PhotoThumbnailCache {
  static let shared = PhotoThumbnailCache()
  private let directory: URL
  private let memory = NSCache<NSString, CGImage>()

  init(directory: URL = URL.cachesDirectory.appending(path: "PhotoThumbnails")) {
    self.directory = directory
    memory.countLimit = 200
    memory.totalCostLimit = 40 * 1024 * 1024
  }

  func sources(in container: ModelContainer) throws -> PhotoThumbnail.Sources {
    var descriptor = FetchDescriptor<DoodlePhoto>(predicate: #Predicate { $0.imageData != nil })
    descriptor.propertiesToFetch = [\.photoID, \.role]
    let context = ModelContext(container)
    let rows = try context.fetch(descriptor)
    let groups = Dictionary(grouping: rows, by: { $0.photoID ?? "" })
    let sources = groups.compactMapValues { matches -> PersistentIdentifier? in
      guard matches.count == 1, let row = matches.first, row.role == PhotoLink.Role.kept.rawValue
      else { return nil }
      return row.persistentModelID
    }
    let files = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
    for url in files ?? [] where sources[String(url.lastPathComponent.prefix(36))] == nil {
      try? FileManager.default.removeItem(at: url)
    }
    return sources
  }

  func image(for request: PhotoThumbnail, in container: ModelContainer) -> CGImage? {
    guard !Task.isCancelled else { return nil }
    let name = request.fileName
    if let hit = memory.object(forKey: name as NSString) { return hit }
    let url = directory.appending(path: name)
    let image: CGImage
    if let png = try? Data(contentsOf: url),
       let source = CGImageSourceCreateWithData(png as CFData, nil),
       let cached = CGImageSourceCreateImageAtIndex(source, 0,
         [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) {
      image = cached
    } else {
      guard let resolved = try? DoodlePhoto.resolve(request.picture.drawing, in: ModelContext(container)),
            let rendered = request.picture.render(jpeg: resolved.imageData, pixels: request.size.pixels,
              cornerRadius: request.size.radius) else { return nil }
      image = rendered
      let data = NSMutableData()
      if case .calendar = request.size,
         let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) {
        CGImageDestinationAddImage(destination, image, nil)
        if CGImageDestinationFinalize(destination) {
          try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
          try? (data as Data).write(to: url, options: .atomic)
        }
      }
    }
    memory.setObject(image, forKey: name as NSString, cost: image.bytesPerRow * image.height)
    return image
  }
}
