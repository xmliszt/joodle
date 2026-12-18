import SwiftUI

struct StickerSettingsView: View {
  @Environment(\.scenePhase) private var scenePhase
  @State private var pack: StickerPack?
  @State private var reloadID = 0
  @State private var retryID = 0
  @State private var failedPosters: Set<UUID> = []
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
          if !failedPosters.isEmpty { Text("Some stickers couldn’t load.") }
        }
        if pack?.status == .failed || pack?.status == .partial || !failedPosters.isEmpty {
          Button {
            failedPosters.removeAll()
            retryID += 1
            reload()
          } label: {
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
    .popover(item: Binding(
      get: { share },
      set: { value in
        if value == nil { share?.dismissIfUnused() }
        share = value
      }
    ), attachmentAnchor: .rect(.rect(shareBounds))) { item in
      StickerShareSheet(share: item) { error in
        guard share == nil || share === item else { return }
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
      Text(verbatim: "\(sticker.label) · \(status(for: sticker))")
    }
    .alert("Couldn’t remove sticker.", isPresented: $removalFailed) {
      Button("Done", role: .cancel, action: reload)
    }
  }

  private func status(for sticker: SavedSticker) -> String {
    pack?.isAnimated(sticker) == true ? String(localized: "Animated sticker") : String(localized: "Still sticker")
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

    let modified = pack?.modifiedDate(for: sticker)
    return Button(action: presentShare) {
      StickerThumbnail(url: collection.url(for: sticker), finish: sticker.finish, retryID: retryID) { loaded in
        guard let modified, pack?.modifiedDate(for: sticker) == modified else { return }
        if !loaded {
          failedPosters.insert(sticker.id)
        } else if failedPosters.contains(sticker.id) {
          failedPosters.remove(sticker.id)
        }
      }
      .id(modified)
      .overlay(alignment: .bottomTrailing) {
        if pack?.isAnimated(sticker) == true {
          Image(systemName: "play.fill")
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 22, height: 22)
            .background(.black.opacity(0.8), in: Circle())
            .padding(5)
            .accessibilityHidden(true)
        }
      }
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 16))
    .accessibilityLabel(sticker.label)
    .accessibilityValue(status(for: sticker))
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
      if !failedPosters.isEmpty {
        failedPosters.formIntersection(updated.savedStickers.compactMap { sticker in
          pack?.modifiedDate(for: sticker) == updated.modifiedDate(for: sticker) ? sticker.id : nil
        })
      }
      pack = updated
      if let pending, !updated.savedStickers.contains(where: { $0.id == pending.id }) {
        self.pending = nil
      }
    } catch {
      guard !Task.isCancelled else { return }
      pending = nil
      failedPosters.removeAll()
      pack = StickerPack()
    }
  }
}
