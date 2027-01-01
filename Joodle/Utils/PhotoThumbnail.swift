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
    let picture: PhotoPicture

    func picture(for current: PhotoThumbnail) -> PhotoPicture? {
      // Keep the photo on screen while a change of mood view loads the other corners.
      if current.size.isCalendar && request.size.isCalendar && current.source == request.source { return picture }
      return current == request ? picture : nil
    }
  }

  enum Size: Equatable {
    case calendar
    case borderedCalendar(side: CGFloat)
    case card(Int)

    var isCalendar: Bool {
      switch self {
      case .calendar, .borderedCalendar: true
      case .card: false
      }
    }

    var calendarBorder: PhotoBorder? {
      switch self {
      case .borderedCalendar(let side): .calendar(side: side)
      case .calendar, .card: nil
      }
    }

    func radius(pixels: Int) -> CGFloat {
      switch self {
      case .calendar: return CGFloat(pixels) / 5
      case .borderedCalendar(let side):
        let border = PhotoBorder.calendar(side: side)
        return CGFloat(pixels) * border.photoRadius / (side - 2 * border.inset)
      case .card: return 0
      }
    }

    /// The width of a line in canvas units.
    var lineWidth: CGFloat {
      switch self {
      // A mood border and its gap take 3 points on each side.
      case .calendar, .borderedCalendar: PhotoDrawingStyle.lineWidth(side: CalendarGridHelper.photoSide - 6)
      case .card: DOODLE_LINE_WIDTH
      }
    }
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
    case .borderedCalendar(let side): "\(source)-border-\(side)"
    case .card(let pixels): "\(source)-card-\(pixels)"
    }
  }
}

actor PhotoThumbnailCache {
  static let shared = PhotoThumbnailCache()
  private let directory: URL
  private let memory = NSCache<NSString, CachedPicture>()

  init(directory: URL = URL.cachesDirectory.appending(path: "PhotoThumbnails")) {
    self.directory = directory
    memory.countLimit = 200
    memory.totalCostLimit = 40 * 1024 * 1024
  }

  private final class CachedPicture {
    let picture: PhotoPicture
    init(_ picture: PhotoPicture) { self.picture = picture }
  }

  struct Preview {
    let key: SHA256.Digest
    let source: String
    let calendar: PhotoPicture
    /// Small, and shown until the card's own picture is ready.
    let card: PhotoPicture

    func picture(for request: PhotoThumbnail) -> PhotoPicture? {
      guard request.source == source else { return nil }
      return request.size.isCalendar ? calendar : card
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
    return "\(picture.photoID)-\(version)-\(pixels)-square-outline.png"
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
    let hit = memory.object(forKey: source as NSString)?.picture
    guard let calendar = hit ?? makeCalendarPicture(picture, name: source, pixels: pixels, in: container),
          let card = render(picture, size: .card(pixels), pixels: pixels, in: container) else { return nil }
    return Preview(key: key, source: source, calendar: calendar, card: card)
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
        makeCalendarPicture(picture, name: name, pixels: pixels, in: container) != nil
      }
      if ready { sources[item.key] = name }
      if let publish, index.isMultiple(of: 24) { await publish(sources) }
    }
    return sources
  }

  private func makeCalendarPicture(
    _ drawing: PhotoDrawing, name: String, pixels: Int, in container: ModelContainer
  ) -> PhotoPicture? {
    // One square file serves every grid width. Only the in-memory copies have rounded corners.
    let data = NSMutableData()
    guard let resolved = try? DoodlePhoto.resolve(drawing.drawing, in: ModelContext(container)),
          let square = drawing.render(jpeg: resolved.imageData, pixels: pixels, cornerRadius: 0,
                                      outlining: PhotoThumbnail.Size.calendar.lineWidth),
          let picture = calendarPicture(square, drawing: drawing, size: .calendar),
          let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil)
    else { return nil }
    CGImageDestinationAddImage(destination, square, nil)
    guard CGImageDestinationFinalize(destination) else { return nil }
    do {
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      try (data as Data).write(to: directory.appending(path: name), options: .atomic)
    } catch {
      return nil
    }
    store(picture, name: name)
    return picture
  }

  func picture(for request: PhotoThumbnail, in container: ModelContainer) -> PhotoPicture? {
    guard !Task.isCancelled else { return nil }
    if let hit = memory.object(forKey: request.name as NSString) { return hit.picture }
    guard let drawing = PhotoDrawing(request.drawing) else { return nil }
    let picture: PhotoPicture
    switch request.size {
    case .calendar, .borderedCalendar:
      let file = directory.appending(path: request.source)
      guard let png = try? Data(contentsOf: file),
            let source = CGImageSourceCreateWithData(png as CFData, nil),
            let cached = CGImageSourceCreateImageAtIndex(source, 0,
              [kCGImageSourceShouldCacheImmediately: true] as CFDictionary),
            CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete,
            let rendered = calendarPicture(cached, drawing: drawing, size: request.size) else {
        try? FileManager.default.removeItem(at: file)
        return nil
      }
      picture = rendered
    case .card(let pixels):
      guard let rendered = render(drawing, size: request.size, pixels: pixels, in: container) else { return nil }
      picture = rendered
    }
    store(picture, name: request.name)
    return picture
  }

  private func store(_ picture: PhotoPicture, name: String) {
    let cost = [picture.photo, picture.lines].map { $0.bytesPerRow * $0.height }.reduce(0, +)
    memory.setObject(CachedPicture(picture), forKey: name as NSString, cost: cost)
  }

  private func render(
    _ drawing: PhotoDrawing, size: PhotoThumbnail.Size, pixels: Int, in container: ModelContainer
  ) -> PhotoPicture? {
    guard let resolved = try? DoodlePhoto.resolve(drawing.drawing, in: ModelContext(container)) else { return nil }
    return drawing.picture(
      jpeg: resolved.imageData, pixels: pixels, cornerRadius: size.radius(pixels: pixels),
      lineWidth: size.lineWidth)
  }

  private func calendarPicture(_ square: CGImage, drawing: PhotoDrawing, size: PhotoThumbnail.Size) -> PhotoPicture? {
    let pixels = square.width
    let radius = size.radius(pixels: pixels)
    let bounds = CGRect(x: 0, y: 0, width: pixels, height: pixels)
    guard let space = CGColorSpace(name: CGColorSpace.sRGB),
          let context = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8,
            bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
          let lines = drawing.lines(pixels: pixels, cornerRadius: radius, lineWidth: size.lineWidth) else { return nil }
    context.addPath(CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil))
    context.clip()
    context.draw(square, in: bounds)
    guard let photo = context.makeImage() else { return nil }
    return PhotoPicture(photo: photo, lines: lines, calendarBorder: size.calendarBorder)
  }
}
