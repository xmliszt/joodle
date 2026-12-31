import SwiftData
import SwiftUI

struct StickerSource: Identifiable, Hashable {
  let id: UUID
  let drawingData: Data
  let ink: UIColor
  /// The color of the lines on a kept photo.
  let photoInk: UIColor

  init?(doodles: [Doodle], index: Int, ink: UIColor, style: UIUserInterfaceStyle) {
    guard doodles.indices.contains(index), !doodles[index].drawingData.isEmpty else { return nil }
    let selected = doodles[index]
    id = selected.id
    drawingData = selected.drawingData
    self.ink = ink.resolvedColor(with: UITraitCollection(userInterfaceStyle: style))
    photoInk = ink.onPhoto
  }

  /// Read the photo this doodle keeps. A traced or missing photo gives `nil`.
  @concurrent
  func photo(in container: ModelContainer) async -> Data? {
    try? DoodlePhoto.resolve(drawingData, in: ModelContext(container))?.imageData
  }
}

struct StickerPresentation: ViewModifier {
  @Binding var source: StickerSource?

  func body(content: Content) -> some View {
    content
      .fullScreenCover(item: $source) { selection in
        StickerPreview(source: selection)
          .id(selection)
      }
  }
}
