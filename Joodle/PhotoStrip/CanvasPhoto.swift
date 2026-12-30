import SwiftUI

struct CanvasPhoto: Equatable {
  enum Role: Equatable { case traced, kept(PhotoInk) }
  let image: UIImage
  let position: PhotoPosition
  let role: Role

  var ink: PhotoInk? {
    if case .kept(let ink) = role { return ink }
    return nil
  }

  var stop: PhotoStop {
    switch role {
    case .traced: .paper
    case .kept: .kept
    }
  }

  static func result(
    hasLines: Bool, image: UIImage?, position: PhotoPosition, stop: PhotoStop, ink: PhotoInk,
    enabled: Bool, existing: CanvasPhoto?
  ) -> CanvasPhoto? {
    guard hasLines, let image else { return nil }
    if !enabled {
      guard let existing, existing.stop == .kept else { return nil }
      if existing.image !== image { return existing }
      guard stop == .kept else { return nil }
    }
    return CanvasPhoto(image: image, position: position, role: stop == .kept ? .kept(ink) : .traced)
  }
}
