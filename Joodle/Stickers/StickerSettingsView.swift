import SwiftUI

struct StickerSettingsView: View {
  @Environment(\.scenePhase) private var scenePhase
  @State private var pack: StickerPack?
  @State private var reloadID = 0
  @State private var removalFailed = false
  @State private var collection: StickerCollection?
  @State private var pending: SavedSticker?
  @State private var share: StickerShare?
  @State private var shareBounds = CGRect.zero
  @State private var shareFailed = false

  var body: some View {
    ScrollView {
      LazyVStack(alignment: .leading, spacing: 12) {
        switch pack?.status {
        case .none:
          ProgressView()
        case .failed:
          Text("Couldn’t load stickers.")
        case .partial:
          Text("Some stickers couldn’t load.")
        case .empty:
          Text("No stickers yet. Choose a drawing in Joodle and tap Add to Joodle Stickers. You may need to open More first.")
        case .loaded:
          EmptyView()
        }
        if pack?.status == .failed || pack?.status == .partial {
          Button(action: reload) {
            Text("Retry").frame(minWidth: 44, minHeight: 44)
          }
        }
        if let collection, let pack, !pack.savedStickers.isEmpty {
          LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 12)], spacing: 12) {
            ForEach(pack.savedStickers) { sticker in
              GeometryReader { proxy in
                tile(sticker, in: collection, bounds: proxy.frame(in: .named("stickerGrid")))
              }
              .aspectRatio(1, contentMode: .fit)
            }
          }
          Text("Removing a sticker from this device won’t change your drawing or sent messages.")
            .font(.footnote)
            .foregroundStyle(.secondary)
        }
      }
      .padding(16)
    }
    .coordinateSpace(name: "stickerGrid")
    .background(Color(uiColor: .systemGroupedBackground))
    .navigationTitle("Stickers")
    .task(id: reloadID) { await load() }
    .onReceive(NotificationCenter.default.publisher(for: .stickerCollectionDidChange)) { _ in reload() }
    .onChange(of: scenePhase) { if scenePhase == .active { reload() } }
    .popover(item: $share, attachmentAnchor: .rect(.rect(shareBounds))) { item in
      StickerShareSheet(share: item) { error in
        share = nil
        shareFailed = error != nil
      }
    }
    .alert("Couldn’t share sticker.", isPresented: $shareFailed) {
      Button("Done", role: .cancel, action: reload)
    }
    .alert("Delete sticker?", isPresented: Binding(
      get: { pending != nil }, set: { if !$0 { pending = nil } }
    ), presenting: pending) { sticker in
      Button("Delete", role: .destructive) {
        do {
          try collection?.remove(sticker)
        } catch {
          removalFailed = true
        }
      }
      Button("Cancel", role: .cancel) {}
    } message: { sticker in
      Text(sticker.label)
    }
    .alert("Couldn’t remove sticker.", isPresented: $removalFailed) {
      Button("Done", role: .cancel, action: reload)
    }
  }

  private func tile(_ sticker: SavedSticker, in collection: StickerCollection, bounds: CGRect) -> some View {
    func presentShare() {
      do {
        shareBounds = bounds
        share = try StickerShare(sticker, from: collection)
      } catch {
        shareFailed = true
      }
    }

    return Button(action: presentShare) {
      RoundedRectangle(cornerRadius: 16)
        .fill(Color(uiColor: .secondarySystemGroupedBackground))
        .overlay {
          StickerThumbnail(url: collection.url(for: sticker))
            .padding(8)
        }
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 16))
    .accessibilityLabel(sticker.label)
    .accessibilityAction(named: "Share", presentShare)
    .accessibilityAction(named: "Delete") { pending = sticker }
    .onKeyPress(.delete) {
      pending = sticker
      return .handled
    }
    .contextMenu {
      Button("Share", systemImage: "square.and.arrow.up", action: presentShare)
      Button("Delete", systemImage: "trash", role: .destructive) { pending = sticker }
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

private struct StickerThumbnail: View {
  let url: URL
  @State private var image: UIImage?

  var body: some View {
    Group {
      if let image {
        Image(uiImage: image).resizable().scaledToFit()
      } else {
        ProgressView()
      }
    }
    .task(id: url) {
      image = await thumbnail()
    }
  }

  @concurrent
  private func thumbnail() async -> UIImage? {
    guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
      CGImageSourceGetCount(source) > 0,
      let image = CGImageSourceCreateImageAtIndex(source, CGImageSourceGetCount(source) - 1, nil)
    else { return nil }
    return UIImage(cgImage: image)
  }
}
