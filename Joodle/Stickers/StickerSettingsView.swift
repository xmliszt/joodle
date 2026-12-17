import SwiftUI

struct StickerSettingsView: View {
  @Environment(\.dynamicTypeSize) private var typeSize
  @State private var stickers: [SavedSticker] = []
  @State private var failed = false
  @State private var collection: StickerCollection?
  @State private var pending: SavedSticker?

  var body: some View {
    List {
      if collection == nil && failed {
        Text("Couldn’t load stickers.")
        Button("Retry", action: load)
      } else if stickers.isEmpty {
        Text("No stickers yet. Choose a drawing in Joodle and tap the sticker icon to the left of the date.")
      } else if let collection {
        Section {
          ForEach(stickers) { sticker in
            let layout = typeSize.isAccessibilitySize
              ? AnyLayout(VStackLayout(alignment: .leading))
              : AnyLayout(HStackLayout())
            layout {
              if let image = UIImage(contentsOfFile: collection.url(for: sticker).path) {
                Image(uiImage: image).resizable().scaledToFit()
                  .frame(width: 72, height: 72)
                  .accessibilityHidden(true)
              }
              Text(sticker.label)
              if !typeSize.isAccessibilitySize { Spacer() }
              Button(role: .destructive) {
                pending = sticker
              } label: {
                Text("Remove")
                  .frame(minWidth: 44, minHeight: 44)
                  .contentShape(Rectangle())
              }
              .buttonStyle(.borderless)
              .accessibilityLabel("Remove \(sticker.label)")
            }
          }
        } footer: {
          Text("Removing a sticker from this device won’t change your drawing or sent messages.")
        }
      }
    }
    .navigationTitle("Stickers")
    .task { load() }
    .alert("Remove sticker?", isPresented: Binding(
      get: { pending != nil }, set: { if !$0 { pending = nil } }
    ), presenting: pending) { sticker in
      Button("Remove", role: .destructive) {
        do {
          try collection?.remove(sticker)
          stickers.removeAll { $0.id == sticker.id }
        } catch {
          failed = true
        }
      }
      .accessibilityLabel("Remove \(sticker.label)")
      Button("Cancel", role: .cancel) {}
    } message: { sticker in
      Text(sticker.label)
    }
    .alert("Couldn’t remove sticker.", isPresented: Binding(
      get: { failed && collection != nil }, set: { failed = $0 }
    )) {
      Button("Done", role: .cancel) { load() }
    }
  }

  private func load() {
    do {
      let store = try StickerCollection()
      stickers = try store.stickers()
      collection = store
      failed = false
    } catch {
      collection = nil
      failed = true
    }
  }
}
