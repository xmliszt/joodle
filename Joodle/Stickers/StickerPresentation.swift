import SwiftUI

struct StickerSource: Identifiable, Hashable {
  let id: UUID
  let drawingData: Data
  let ink: UIColor

  init?(doodles: [Doodle], index: Int, ink: UIColor) {
    guard doodles.indices.contains(index), !doodles[index].drawingData.isEmpty else { return nil }
    let selected = doodles[index]
    id = selected.id
    drawingData = selected.drawingData
    self.ink = ink
  }
}

struct StickerPresentation: ViewModifier {
  @Binding var source: StickerSource?
  let date: Date?
  let index: Int
  @Environment(\.layoutContext) private var layoutContext
  @State private var pending: StickerAddition?
  @State private var added: StickerAddition?

  func body(content: Content) -> some View {
    content
      .overlay(alignment: .bottom) {
        StickerConfirmation(addition: $added)
      }
      .onChange(of: date) { added = nil }
      .onChange(of: index) { added = nil }
      .onChange(of: source?.id) { if source != nil { added = nil } }
      .sheet(item: $source, onDismiss: {
        added = pending
        pending = nil
      }) { selection in
        let preview = StickerPreview(source: selection) { saved in
          pending = saved
          source = nil
        }
        .id(selection)
        if layoutContext.horizontalSizeClass == .regular {
          preview
        } else {
          preview.presentationDetents([.height(620), .large])
        }
      }
  }
}
