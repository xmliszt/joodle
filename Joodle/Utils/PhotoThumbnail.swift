import Combine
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

  /// Publish the saves that can change a picture, on the main thread.
  static func drawingChanges(in container: ModelContainer) -> some Publisher<Notification, Never> {
    NotificationCenter.default.publisher(for: ModelContext.didSave)
      // Checked before moving to the main thread, because the saving context and its container can be gone by then.
      .filter { drawingsChanged($0, in: container) }
      .receive(on: RunLoop.main)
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

  struct Preview {
    let key: SHA256.Digest
    let source: String
    let image: CGImage

    func image(for request: PhotoThumbnail) -> CGImage? {
      request.source == source ? image : nil
    }
  }

  private typealias Pictures = [SHA256.Digest: (picture: PhotoDrawing, name: String)]

  private static func name(
    for picture: PhotoDrawing, key: SHA256.Digest, copies: [PersistentIdentifier], pixels: Int
  ) throws -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    // Restoring a backup can reuse a photo ID and the same lines in a new row.
    var hash = SHA256()
    hash.update(data: try encoder.encode(copies.sorted()))
    hash.update(data: Data(key))
    let version = hash.finalize().map { String(format: "%02x", $0) }.joined()
    return "\(picture.photoID)-\(version)-\(pixels).png"
  }

  func prepareSaved(_ picture: PhotoDrawing, in container: ModelContainer, pixels: Int) throws -> Preview? {
    let id = picture.photoID.uuidString
    let kept = PhotoLink.Role.kept.rawValue
    let descriptor = FetchDescriptor<DoodlePhoto>(predicate: #Predicate {
      $0.photoID == id && $0.role == kept && $0.imageData != nil
    })
    let copies = try ModelContext(container).fetchIdentifiers(descriptor)
    let key = SHA256.hash(data: picture.drawing)
    let source = try Self.name(for: picture, key: key, copies: copies, pixels: pixels)
    let hit = memory.object(forKey: source as NSString)
    guard let image = hit ?? makeCalendarImage(picture, name: source, pixels: pixels, in: container) else { return nil }
    return Preview(key: key, source: source, image: image)
  }

  @concurrent
  private static func pictures(in container: ModelContainer, pixels: Int) async throws -> Pictures {
    let context = ModelContext(container)
    let kept = PhotoLink.Role.kept.rawValue
    var descriptor = FetchDescriptor<DoodlePhoto>(predicate: #Predicate { $0.role == kept && $0.imageData != nil })
    descriptor.propertiesToFetch = [\.photoID]
    let rows = try context.fetch(descriptor)
    let photos = Dictionary(grouping: rows, by: { $0.photoID ?? "" })
      .mapValues { $0.map(\.persistentModelID) }
    guard !photos.isEmpty else { return [:] }

    var pictures = Pictures()
    var days = FetchDescriptor<DayEntry>()
    days.propertiesToFetch = [\.drawingData, \.extraDoodlesData]
    try context.enumerate(days, batchSize: 32) { day in
      try Task.checkCancellation()
      for drawing in day.drawingBytes {
        guard let picture = PhotoDrawing(drawing), let copies = photos[picture.photoID.uuidString] else { continue }
        let digest = SHA256.hash(data: drawing)
        let name = try Self.name(for: picture, key: digest, copies: copies, pixels: pixels)
        pictures[digest] = (picture, name)
      }
    }
    return pictures
  }

  /// Prepare the live calendar pictures at launch and after a save or import.
  func prepare(
    in container: ModelContainer, pixels: Int,
    publish: (@MainActor @Sendable (PhotoThumbnail.Sources) -> Void)? = nil
  ) async throws -> PhotoThumbnail.Sources {
    var pending = try await Self.pictures(in: container, pixels: pixels)
    try Task.checkCancellation()
    let files = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
    var obsolete = Set(files)
    var sources = PhotoThumbnail.Sources()
    for (key, item) in pending where obsolete.remove(item.name) != nil {
      sources[key] = item.name
      pending.removeValue(forKey: key)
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
        makeCalendarImage(picture, name: name, pixels: pixels, in: container) != nil
      }
      if ready { sources[item.key] = name }
      if let publish, index.isMultiple(of: 24) { await publish(sources) }
    }
    return sources
  }

  private func makeCalendarImage(_ picture: PhotoDrawing, name: String, pixels: Int, in container: ModelContainer) -> CGImage? {
    let data = NSMutableData()
    guard let image = render(picture, pixels: pixels, radius: CGFloat(pixels) / 5, in: container),
          let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
    else { return nil }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { return nil }
    do {
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      try (data as Data).write(to: directory.appending(path: name), options: .atomic)
    } catch {
      return nil
    }
    store(image, name: name)
    return image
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
