import SwiftUI

@Observable
private final class StickerBookShare {
  var item: StickerShare? {
    willSet {
      if newValue == nil { item?.dismissIfUnused() }
    }
  }
}

struct StickerSettingsView: View {
  @Environment(\.scenePhase) private var scenePhase
  @State private var pack: StickerPack?
  @State private var reloadID = 0
  @State private var retryID = 0
  @State private var failedPosters: Set<UUID> = []
  @State private var removalFailed = false
  @State private var collection: StickerCollection?
  @State private var pending: SavedSticker?
  @State private var sharing = StickerBookShare()
  @State private var bookBounds = CGRect.zero
  @State private var turning = false
  @State private var shareFailed = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.layoutContext) private var layoutContext
  @State private var page = 0
  @State private var posters = StickerBookPosters()

  private var shareIndex: Int? {
    guard let sharedID = sharing.item?.stickerID else { return nil }
    return pack?.savedStickers.firstIndex { $0.id == sharedID }
  }

  private func pages(spread: Bool) -> StickerPages {
    StickerPages(stickers: pack?.savedStickers.count ?? 0, page: page, spread: spread, sharing: shareIndex)
  }

  private var shareBounds: CGRect {
    guard let index = shareIndex else { return bookBounds }
    let pages = pages(spread: bookBounds.width > bookBounds.height)
    let anchor = StickerPageLayout.anchor(index: index, pages: pages, book: bookBounds)
    return anchor.isEmpty ? bookBounds : anchor
  }

  var body: some View {
    GeometryReader { proxy in
      let wide = (layoutContext.idiom == .pad || layoutContext.layoutClass == .wide) && proxy.size.width >= 700 && proxy.size.width > proxy.size.height
      let pages = pages(spread: wide)
      VStack(spacing: 14) {
        StickerHeader(book: true)
        if pack?.status == .failed || pack?.status == .partial || !failedPosters.isEmpty {
          HStack {
            Text(pack?.status == .failed ? "Couldn’t load stickers." : "Some stickers couldn’t load.")
            Button {
              failedPosters.removeAll()
              retryID += 1
              reload()
            } label: {
              Text("Retry").frame(minWidth: 44, minHeight: 44)
            }
          }
          .font(.subheadline)
        }
        GeometryReader { space in
          let width = min(space.size.width, space.size.height * (wide ? 1.66 : 0.84))
          let height = min(space.size.height, width * (wide ? 0.9 : 1.8))
          Group {
            if let collection, let pack, !pack.savedStickers.isEmpty {
              if reduceMotion || pages.count <= pages.stride {
                HStack(spacing: 0) {
                  ForEach(0..<pages.stride, id: \.self) { offset in
                    paper(pages.first + offset, pages: pages, pack: pack, collection: collection)
                  }
                }
                .simultaneousGesture(DragGesture(minimumDistance: 25).onEnded { value in
                  let delta = value.translation
                  guard abs(delta.width) > abs(delta.height) else { return }
                  page = (delta.width < 0 ? pages.next : pages.previous) ?? pages.first
                })
              } else {
                StickerBook(pages: pages, page: $page, turning: $turning) { index in
                  paper(index, pages: pages, pack: pack, collection: collection)
                }
                .onDisappear { turning = false }
                .id(posters.id)
                .id(retryID)
                .id(wide)
              }
            } else {
              StickerPaper()
                .overlay {
                  if pack == nil {
                    ProgressView()
                  } else if pack?.status == .empty {
                    ScrollView {
                      Text("No stickers yet. Choose a drawing in Joodle and tap Add to Joodle Stickers. You may need to open More first.")
                        .foregroundStyle(.black.opacity(0.72))
                        .multilineTextAlignment(.center)
                        .padding(32)
                    }
                    .defaultScrollAnchor(.center)
                  }
                }
            }
          }
          .frame(width: width, height: height)
          .clipShape(.rect(cornerRadius: 6))
          .background {
            ForEach(1...4, id: \.self) { index in
              RoundedRectangle(cornerRadius: 6)
                .fill(index.isMultiple(of: 2) ? Color.white : Color(white: 0.75))
                .offset(y: CGFloat(5 - index) * 1.5)
            }
            .background(Color(red: 0.14, green: 0.33, blue: 0.59), in: RoundedRectangle(cornerRadius: 14).inset(by: -6))
            .shadow(color: .black.opacity(0.24), radius: 12, y: 9)
          }
          .overlay {
            StickerBinding(spread: wide && pack?.savedStickers.isEmpty == false)
              .opacity(turning ? 0 : 1)
          }
          .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("stickerBook")) } action: { bookBounds = $0 }
          .position(x: space.size.width / 2, y: space.size.height / 2)
        }
        HStack(spacing: 24) {
          turn(pages, forward: false)
          Text(pages.label)
            .font(.headline).monospacedDigit()
            .lineLimit(1).minimumScaleFactor(0.6)
            .frame(minWidth: 70)
          turn(pages, forward: true)
        }
      }
      .padding(.horizontal, 18)
      .padding(.vertical, 8)
      .onChange(of: pages) { page = pages.first }
    }
    .coordinateSpace(name: "stickerBook")
    .background(StickerSurface())
    .task(id: reloadID) { await load() }
    .onReceive(NotificationCenter.default.publisher(for: .stickerCollectionDidChange)) { _ in reload() }
    .onChange(of: scenePhase) { if scenePhase == .active { reload() } }
    .popover(item: $sharing.item, attachmentAnchor: .rect(.rect(shareBounds))) { item in
      StickerShareSheet(share: item) { error in
        guard sharing.item == nil || sharing.item === item else { return }
        sharing.item = nil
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
      let detail = String(localized: "Removing a sticker from this device won’t change your drawing or sent messages.")
      Text(verbatim: "\(sticker.label) · \(status(for: sticker))\n\n\(detail)")
    }
    .alert("Couldn’t remove sticker.", isPresented: $removalFailed) {
      Button("Done", role: .cancel, action: reload)
    }
  }

  private func turn(_ pages: StickerPages, forward: Bool) -> some View {
    Button {
      if let target = pages.target(forward: forward, turning: turning) { page = target }
    } label: {
      Image(systemName: forward ? "chevron.right" : "chevron.left")
        .font(.system(size: 17, weight: .semibold))
        .frame(width: 44, height: 44)
        .background(.background.opacity(0.8), in: Circle())
    }
    .buttonStyle(.plain)
    .accessibilityLabel(forward ? "Next page" : "Previous page")
    .keyboardShortcut(forward ? .rightArrow : .leftArrow, modifiers: [])
    .disabled(pages.target(forward: forward, turning: turning) == nil)
  }

  private func paper(_ index: Int, pages: StickerPages, pack: StickerPack, collection: StickerCollection) -> some View {
    StickerPaper(left: pages.stride == 2 && index.isMultiple(of: 2))
      .overlay {
        GeometryReader { proxy in
          let width = proxy.size.width
          let height = proxy.size.height
          let layout = StickerPageLayout(size: proxy.size)
          let stickers = pack.savedStickers.dropFirst(index * StickerPages.capacity).prefix(StickerPages.capacity)
          ForEach(Array(stickers.enumerated()), id: \.element.id) { slot, sticker in
            tile(sticker, in: collection)
              .frame(width: layout.side, height: layout.side)
              .rotationEffect(.degrees([-7, 9, -13, 7, -8, 9][slot]))
              .position(layout.center(slot: slot))
          }
          if index < pages.count {
            Text((index + 1).formatted()).font(.system(size: 14, weight: .medium))
              .foregroundStyle(.brown).position(x: width / 2, y: height * 0.965)
              .accessibilityHidden(true)
          }
        }
      }
  }

  private func status(for sticker: SavedSticker) -> String {
    pack?.isAnimated(sticker) == true ? String(localized: "Animated sticker") : String(localized: "Still sticker")
  }

  private func tile(_ sticker: SavedSticker, in collection: StickerCollection) -> some View {
    func presentShare() {
      do {
        sharing.item = try StickerShare(sticker, from: collection)
      } catch {
        shareFailed = true
      }
    }

    let modified = pack?.modifiedDate(for: sticker)
    return Button(action: presentShare) {
      StickerThumbnail(url: collection.url(for: sticker), finish: sticker.finish, retryID: retryID, cache: posters) { loaded in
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
      if pack?.savedStickers.map(\.filename) != updated.savedStickers.map(\.filename)
        || updated.savedStickers.contains(where: { pack?.modifiedDate(for: $0) != updated.modifiedDate(for: $0) }) {
        posters = StickerBookPosters()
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
