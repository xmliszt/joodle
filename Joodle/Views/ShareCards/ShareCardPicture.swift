//
//  ShareCardPicture.swift
//  Joodle
//

import SwiftData
import SwiftUI

/// What a share card shows for a drawing whose kept photo is on the device.
enum ShareCardPicture {
  /// The photo with the outline of its lines, and the lines.
  case finished(PhotoPicture)
  /// The photo alone, for a video that draws the lines itself.
  case replay(photo: CGImage)
}

/// The pictures of a card by drawing. A drawing that is missing here shows its lines.
typealias ShareCardPictures = [Data: ShareCardPicture]

extension EnvironmentValues {
  @Entry var shareCardPictures: ShareCardPictures = [:]
}

extension ShareCardPicture {
  /// Render every drawing whose kept photo is in `container`, as `style` shows it.
  @concurrent
  static func load(
    _ drawings: [Data], for style: ShareCardStyle, in container: ModelContainer
  ) async -> ShareCardPictures {
    var pictures = ShareCardPictures()
    let context = ModelContext(container)
    for drawing in drawings where !Task.isCancelled {
      pictures[drawing] = autoreleasepool {
        guard let doodle = PhotoDrawing(drawing),
              let jpeg = try? DoodlePhoto.resolve(drawing, in: context)?.imageData else { return nil }
        let pixels = style.drawingPixels
        if style.isVideoStyle {
          return doodle.render(jpeg: jpeg, pixels: pixels, cornerRadius: 0, outlining: nil).map { .replay(photo: $0) }
        }
        return doodle.picture(jpeg: jpeg, pixels: pixels, lineWidth: style.photoLineWidth).map { .finished($0) }
      }
    }
    return pictures
  }
}

/// Keeps the pictures of a card's days loaded, also when a photo arrives while the card is open.
struct ShareCardPictureLoader: ViewModifier {
  let drawings: [Data]
  let style: ShareCardStyle
  @Binding var pictures: ShareCardPictures

  @Environment(\.modelContext) private var context
  @Environment(\.cloudSyncManager) private var sync

  private struct Request: Equatable {
    let drawings: [Data]
    let style: ShareCardStyle
    let importedAt: Date?
  }

  func body(content: Content) -> some View {
    let request = Request(drawings: drawings, style: style, importedAt: sync.lastObservedImport)
    content.task(id: request) {
      let loaded = await ShareCardPicture.load(request.drawings, for: request.style, in: context.container)
      if !Task.isCancelled { pictures = loaded }
    }
  }
}

/// The border that shows a day's mood around its picture, in card units.
/// A card unit is 0.295 pt in the preview on a 402 pt wide iPhone.
struct ShareCardMoodBorder {
  let width: CGFloat
  let gap: CGFloat = 3.4
  let cornerRadius: CGFloat

  static let day = ShareCardMoodBorder(width: 13.6, cornerRadius: 80)
  static let cell = ShareCardMoodBorder(width: 6.8, cornerRadius: 16)
}
