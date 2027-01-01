import Foundation

struct PendingPhotos: Codable, Equatable {
  var replaced = [UUID: Date]()
}
