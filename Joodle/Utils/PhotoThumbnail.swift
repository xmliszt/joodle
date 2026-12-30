import CryptoKit
import Foundation
import ImageIO
import SwiftData
import UniformTypeIdentifiers

struct PhotoThumbnail: Equatable {
  typealias Sources = [SHA256.Digest: String]

  struct Result {
    let request: PhotoThumbnail
    let image: CGImage

    func image(for current: PhotoThumbnail) -> CGImage? {
      current == request ? image : nil
    }
  }

  enum Size: Equatable {
    case calendar
    case card(Int)
  }

  let drawing: Data
  let source: String
  let size: Size

  init?(_ drawing: Data, sources: Sources, size: Size) {
    guard let source = sources[SHA256.hash(data: drawing)] else { return nil }
    self.drawing = drawing
    self.source = source
    self.size = size
  }

  static func drawingsChanged(_ notification: Notification, in container: ModelContainer) -> Bool {
    if let context = notification.object as? ModelContext, context.container !== container { return false }
    let keys: [ModelContext.NotificationKey] = [.insertedIdentifiers, .updatedIdentifiers, .deletedIdentifiers]
    let changes = keys.flatMap { notification.userInfo?[$0.rawValue] as? [PersistentIdentifier] ?? [] }
    return changes.isEmpty || changes.contains { $0.entityName == "DayEntry" || $0.entityName == "DoodlePhoto" }
  }

  var name: String {
    switch size {
    case .calendar: source
    case .card(let pixels): "\(source)-card-\(pixels)"
    }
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

  /// Prepare the live calendar pictures at launch and after a save or import.
  func prepare(
    in container: ModelContainer, pixels: Int,
    publish: (@MainActor @Sendable (PhotoThumbnail.Sources) -> Void)? = nil
  ) async throws -> PhotoThumbnail.Sources {
    let context = ModelContext(container)
    var descriptor = FetchDescriptor<DoodlePhoto>()
    descriptor.propertiesToFetch = [\.photoID, \.role]
    let rows = try context.fetch(descriptor)
    let groups = Dictionary(grouping: rows, by: { $0.photoID ?? "" })
    let photos = groups.compactMapValues { matches -> PersistentIdentifier? in
      guard matches.count == 1, let row = matches.first, row.role == PhotoLink.Role.kept.rawValue
      else { return nil }
      return row.persistentModelID
    }
    let files = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
    var obsolete = Set(files)
    var sources = PhotoThumbnail.Sources()
    var pending = [SHA256.Digest: (picture: PhotoDrawing, name: String)]()
    let marker = Data("\"photo\"".utf8)
    var days = FetchDescriptor<DayEntry>()
    days.propertiesToFetch = [\.drawingData, \.extraDoodlesData]
    if !photos.isEmpty {
      try context.enumerate(days, batchSize: 32) { day in
        try Task.checkCancellation()
        for drawing in day.drawingBytes where drawing.range(of: marker) != nil {
          guard let picture = PhotoDrawing(drawing), let row = photos[picture.photoID.uuidString] else { continue }
          let digest = SHA256.hash(data: drawing)
          // Restoring a backup can reuse a photo ID and the same lines in a new row.
          let encoder = JSONEncoder()
          encoder.outputFormatting = .sortedKeys
          var hash = SHA256()
          hash.update(data: try encoder.encode(row))
          hash.update(data: Data(digest))
          let key = hash.finalize().map { String(format: "%02x", $0) }.joined()
          let name = "\(picture.photoID)-\(key)-\(pixels).png"
          if obsolete.remove(name) != nil {
            sources[digest] = name
          } else if sources[digest] == nil {
            pending[digest] = (picture, name)
          }
        }
      }
    }
    for name in obsolete {
      memory.removeObject(forKey: name as NSString)
      try? FileManager.default.removeItem(at: directory.appending(path: name))
    }
    if let publish, !pending.isEmpty { await publish(sources) }
    for (index, item) in pending.enumerated() {
      try Task.checkCancellation()
      let (picture, name) = item.value
      let ready = autoreleasepool {
        makeCalendarImage(picture, name: name, pixels: pixels, in: container)
      }
      if ready { sources[item.key] = name }
      if let publish, index.isMultiple(of: 24) { await publish(sources) }
    }
    return sources
  }

  private func makeCalendarImage(_ picture: PhotoDrawing, name: String, pixels: Int, in container: ModelContainer) -> Bool {
    guard let image = render(picture, pixels: pixels, radius: CGFloat(pixels) / 5, in: container) else { return false }
    store(image, name: name)
    let data = NSMutableData()
    if let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) {
      CGImageDestinationAddImage(destination, image, nil)
      if CGImageDestinationFinalize(destination) {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? (data as Data).write(to: directory.appending(path: name), options: .atomic)
      }
    }
    return true
  }

  func image(for request: PhotoThumbnail, in container: ModelContainer) -> CGImage? {
    guard !Task.isCancelled else { return nil }
    if let hit = memory.object(forKey: request.name as NSString) { return hit }
    let image: CGImage
    switch request.size {
    case .calendar:
      let file = directory.appending(path: request.name)
      guard let png = try? Data(contentsOf: file),
            let source = CGImageSourceCreateWithData(png as CFData, nil),
            let cached = CGImageSourceCreateImageAtIndex(source, 0,
              [kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
            CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else {
        try? FileManager.default.removeItem(at: file)
        return nil
      }
      image = cached
    case .card(let pixels):
      guard let picture = PhotoDrawing(request.drawing),
            let rendered = render(picture, pixels: pixels, radius: 0, in: container) else { return nil }
      image = rendered
    }
    store(image, name: request.name)
    return image
  }

  private func store(_ image: CGImage, name: String) {
    memory.setObject(image, forKey: name as NSString, cost: image.bytesPerRow * image.height)
  }

  private func render(_ picture: PhotoDrawing, pixels: Int, radius: CGFloat, in container: ModelContainer) -> CGImage? {
    guard let resolved = try? DoodlePhoto.resolve(picture.drawing, in: ModelContext(container)) else { return nil }
    return picture.render(jpeg: resolved.imageData, pixels: pixels, cornerRadius: radius)
  }
}
