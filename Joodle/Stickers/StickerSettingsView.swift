import SwiftUI

struct StickerSettingsView: View {
  @Environment(\.dynamicTypeSize) private var typeSize
  @Environment(\.scenePhase) private var scenePhase
  @State private var pack: StickerPack?
  @State private var reloadID = 0
  @State private var removalFailed = false
  @State private var collection: StickerCollection?
  @State private var pending: SavedSticker?

  var body: some View {
    List {
      switch pack?.status {
      case .none:
        ProgressView()
      case .failed:
        Text("Couldn’t load stickers.")
        Button("Retry", action: reload)
      case .partial:
        Text("Some stickers couldn’t load.")
        Button("Retry", action: reload)
      case .empty:
        Text("No stickers yet. Choose a drawing in Joodle and tap Add to Joodle Stickers. You may need to open More first.")
      case .loaded:
        EmptyView()
      }
      if let collection, let pack, !pack.savedStickers.isEmpty {
        Section {
          ForEach(pack.savedStickers) { sticker in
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
    .task(id: reloadID) { await load() }
    .onReceive(NotificationCenter.default.publisher(for: .stickerCollectionDidChange)) { _ in reload() }
    .onChange(of: scenePhase) { if scenePhase == .active { reload() } }
    .alert("Remove sticker?", isPresented: Binding(
      get: { pending != nil }, set: { if !$0 { pending = nil } }
    ), presenting: pending) { sticker in
      Button("Remove", role: .destructive) {
        do {
          try collection?.remove(sticker)
        } catch {
          removalFailed = true
        }
      }
      .accessibilityLabel("Remove \(sticker.label)")
      Button("Cancel", role: .cancel) {}
    } message: { sticker in
      Text(sticker.label)
    }
    .alert("Couldn’t remove sticker.", isPresented: $removalFailed) {
      Button("Done", role: .cancel, action: reload)
    }
  }

  private func reload() {
    reloadID += 1
  }

  private func load() async {
    do {
      let store = try collection ?? StickerCollection()
      let updated = try await (pack ?? StickerPack()).refreshed(from: store)
      try Task.checkCancellation()
      collection = store
      pack = updated
      if let pending, !updated.savedStickers.contains(where: { $0.id == pending.id }) {
        self.pending = nil
      }
    } catch {
      guard !Task.isCancelled else { return }
      pending = nil
      pack = StickerPack()
    }
  }
}
