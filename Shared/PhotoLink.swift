import Foundation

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
