import Foundation
import SwiftData

@Model
final class DoodlePhoto {
  private(set) var photoID: String?
  @Attribute(.externalStorage) private(set) var imageData: Data?
  private(set) var createdAt: Date?
  private(set) var role: String?

  init(photoID: UUID, imageData: Data?, createdAt: Date?, role: String) {
    self.photoID = photoID.uuidString
    self.imageData = imageData
    self.createdAt = createdAt
    self.role = role
  }

  static func resolve(_ drawing: Data, in context: ModelContext, editing: Bool = false) throws
    -> (link: PhotoLink, imageData: Data)? {
    guard let link = PhotoLink.read(drawing), editing || link.role == .kept else { return nil }
    let rows = try rows(for: link.photoID, in: context)
    guard let image = Self.image(in: rows, role: link.role) else { return nil }
    return (link, image.data)
  }

  static func image(in rows: [DoodlePhoto], role: PhotoLink.Role) -> (id: PersistentIdentifier, data: Data)? {
    for row in rows where row.role == role.rawValue {
      if let data = row.imageData, DoodlePhotoJPEG.isImage(data) { return (row.persistentModelID, data) }
    }
    return nil
  }

  static func rows(for photoID: UUID, in context: ModelContext) throws -> [DoodlePhoto] {
    let id = photoID.uuidString
    return try context.fetch(FetchDescriptor<DoodlePhoto>(predicate: #Predicate { $0.photoID == id }))
  }

  /// Read an ID even when a newer placement or role cannot be displayed.
  struct Reference: Decodable {
    let photoID: UUID
    let role: String?

    private enum CodingKeys: CodingKey { case photoID, role }

    init(from decoder: Decoder) throws {
      let fields = try decoder.container(keyedBy: CodingKeys.self)
      photoID = try fields.decode(UUID.self, forKey: .photoID)
      role = try? fields.decode(String.self, forKey: .role)
    }

    static func read(_ data: Data, searchingFor ids: Set<UUID> = []) throws -> Reference? {
      struct Stroke: Decodable { let photo: Reference? }
      func contains(_ byte: UInt8, in bytes: Data) -> Bool {
        bytes.withUnsafeBytes { raw in
          guard let start = raw.baseAddress else { return false }
          return memchr(start, Int32(byte), raw.count) != nil
        }
      }

      if !ids.isEmpty, !data.prefix(4).contains(0), !contains(UInt8(ascii: "\\"), in: data) {
        let key = Data(#""photoID""#.utf8)
        guard let field = data.range(of: key) else { return nil }
        // A second "photoID" needs another capital I. Escaped and wide keys use the decoder.
        let tail = data[field.upperBound...]
        let parts = tail.split(separator: 0x22, maxSplits: 2, omittingEmptySubsequences: false)
        if parts.count == 3, let id = UUID(uuidString: String(decoding: parts[1], as: UTF8.self)),
           !ids.contains(id), !contains(UInt8(ascii: "I"), in: tail) { return nil }
      }
      return try JSONDecoder().decode([Stroke].self, from: data).first?.photo
    }
  }
}

struct PhotoLink: Codable, Equatable {
  enum Role: String, Codable { case kept, traced }
  enum Ink: String, Codable { case black, white }

  var version = 1
  var photoID = UUID()
  var role: Role
  var zoom = 1.0
  var radians = 0.0
  var dx = 0.0
  var dy = 0.0
  var ink: Ink?

  var isValid: Bool { version == 1 && (role == .kept) == (ink != nil) }

  static func read(_ drawing: Data) -> PhotoLink? {
    struct Stroke: Decodable { let photo: PhotoLink? }
    guard let link = try? JSONDecoder().decode([Stroke].self, from: drawing).first?.photo,
          link.isValid else { return nil }
    return link
  }
}
