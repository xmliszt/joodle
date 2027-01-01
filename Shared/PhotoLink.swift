import Foundation

struct PhotoLink: Codable, Equatable {
  enum Role: String, Codable { case kept, traced }

  var version = 1
  var photoID = UUID()
  var role: Role
  var zoom = 1.0
  var radians = 0.0
  var dx = 0.0
  var dy = 0.0

  // The dial accumulates full turns. Reject angles too large to distinguish a one-degree move.
  var isValid: Bool { version == 1 && radians.ulp < .pi / 180 }

  static func mayBePresent(in drawing: Data) -> Bool {
    // Escaped keys and UTF-16 or UTF-32 JSON need the decoder.
    drawing.range(of: Data(#""photo""#.utf8)) != nil ||
      drawing.prefix(4).contains(0) || drawing.range(of: Data([0x5c])) != nil
  }

  static func read(_ drawing: Data) -> PhotoLink? {
    struct Stroke: Decodable { let photo: PhotoLink? }
    guard mayBePresent(in: drawing),
          let link = try? JSONDecoder().decode([Stroke].self, from: drawing).first?.photo,
          link.isValid else { return nil }
    return link
  }
}
