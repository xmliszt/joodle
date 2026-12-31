import SwiftUI

struct CanvasPhoto: Equatable {
  let image: UIImage
  let position: PhotoPosition
  let role: PhotoLink.Role

  var stop: PhotoStop {
    switch role {
    case .traced: .paper
    case .kept: .kept
    }
  }

  static func result(
    hasLines: Bool, image: UIImage?, position: PhotoPosition, stop: PhotoStop,
    enabled: Bool, existing: CanvasPhoto?
  ) -> CanvasPhoto? {
    guard hasLines else { return nil }
    if !enabled {
      guard let existing, existing.stop == .kept else { return nil }
      guard existing.image === image, stop == .kept else { return existing }
    }
    guard let image else { return existing }
    return CanvasPhoto(image: image, position: position, role: stop == .kept ? .kept : .traced)
  }
}
