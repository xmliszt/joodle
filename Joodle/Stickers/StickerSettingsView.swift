import SwiftUI

struct StickerBookItem {
  let sticker: SavedSticker
  let revision: StickerPack.Revision
}

@Observable
private final class StickerBookShare {
  struct Request: Identifiable {
    let id = UUID()
    let sticker: SavedSticker
    let revision: StickerPack.Revision
    let index: Int
    let layout: StickerBookLayout
  }

  var request: Request?

  var item: StickerShare? {
    willSet {
      if newValue == nil { item?.dismissIfUnused() }
    }
  }
}

struct StickerSettingsView: View {
  private let buttonSide: CGFloat = 44
  private let buttonInset: CGFloat = 14

  @Environment(\.dismiss) private var dismiss
  @Environment(\.scenePhase) private var scenePhase
  @Environment(\.colorScheme) private var colorScheme
  @State private var pack: StickerPack?
  @State private var reloadID = 0
  @State private var retryID = 0
  @State private var failedPosters: Set<UUID> = []
  @State private var removalFailed = false
  @State private var collection: StickerCollection?
  @State private var pending: StickerBookItem?
  @State private var sharing = StickerBookShare()
  @State private var book = StickerBookLayout(bounds: .zero, spread: false, insets: EdgeInsets())
  @State private var turning = false
  @State private var shareFailed = false
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.layoutContext) private var layoutContext
  @State private var page = 0
  @State private var playback = StickerBookPlayback()
  @State private var shredder = StickerShredder()
  @State private var posters = StickerBookPosters()

  /// If `true`, dark mode was on while the book was open on a Duo. The book asks for the light style from then on.
  @State private var staysLight = false

  /// If `true`, this is a Duo, where the clock is on the paper.
  private var clockOnPaper: Bool {
    LayoutSpec.resolve(layoutContext).controlsInSensorBar || layoutContext.hinge != nil
  }

  private var shareIndex: Int? {
    guard let sharedID = sharing.item?.stickerID else { return nil }
    return pack?.savedStickers.firstIndex { $0.id == sharedID }
  }

  private func pages(spread: Bool) -> StickerPages {
    StickerPages(stickers: pack?.savedStickers.count ?? 0, page: page, spread: spread, sharing: shareIndex)
  }

  private var shareBounds: CGRect {
    guard let index = shareIndex else { return book.bounds }
    let pages = pages(spread: book.spread)
    let anchor = StickerPageLayout.anchor(index: index, pages: pages, book: book.bounds, insets: book.insets)
    return anchor.isEmpty ? book.bounds : anchor
  }

  var body: some View {
    GeometryReader { proxy in
      let fullScreen = layoutContext.idiom == .phone
      let cornerRadius = fullScreen ? 0 : buttonInset + buttonSide / 2
      let needsRetry = pack?.status == .failed || pack?.status == .partial || !failedPosters.isEmpty
      let safeArea = fullScreen ? proxy.safeAreaInsets : EdgeInsets()
      let wide = StickerBookLayout.spread(size: proxy.size, context: layoutContext)
      let topInset = needsRetry ? 0 : safeArea.top
      let pageTop = StickerBookLayout.pageTop(topInset: topInset, spread: wide, context: layoutContext)
      let insets = EdgeInsets(top: pageTop, leading: safeArea.leading,
        bottom: safeArea.bottom, trailing: safeArea.trailing)
      let pages = pages(spread: wide)
      let playing = !reduceMotion && !turning && scenePhase == .active && sharing.item == nil
        && sharing.request == nil && pending == nil
      let visible = playing ? pages.first..<(pages.first + pages.stride) : 0..<0
      VStack(spacing: 0) {
        if needsRetry {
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
          .padding(.horizontal, 56)
          .padding(.top, safeArea.top)
        }
        GeometryReader { space in
          let width = fullScreen || wide ? space.size.width : min(space.size.width, space.size.height * 0.86)
          Group {
            if let collection, let pack, !pack.savedStickers.isEmpty {
              if reduceMotion || pages.count <= pages.stride {
                HStack(spacing: 0) {
                  ForEach(0..<pages.stride, id: \.self) { offset in
                    paper(pages.first + offset, pages: pages, pack: pack, collection: collection, insets: insets)
                  }
                }
                .simultaneousGesture(DragGesture(minimumDistance: 25).onEnded { value in
                  let delta = value.translation
                  guard !shredder.busy, abs(delta.width) > abs(delta.height) else { return }
                  if let next = delta.width < 0 ? pages.next : pages.previous {
                    Sound.play(.pageFast)
                    page = next
                  }
                })
              } else {
                StickerBook(pages: pages, page: $page, turning: $turning) { index in
                  paper(index, pages: pages, pack: pack, collection: collection, insets: insets)
                }
                .onDisappear { turning = false }
                .id(posters.id)
                .id(retryID)
                .id(wide)
                .id([insets.top, insets.leading, insets.bottom, insets.trailing])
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
                    .padding(insets)
                  }
                }
            }
          }
          .frame(width: width, height: space.size.height)
          .clipShape(.rect(cornerRadius: cornerRadius, style: .circular))
          .background {
            if !fullScreen {
              ForEach(1...4, id: \.self) { index in
                RoundedRectangle(cornerRadius: cornerRadius, style: .circular)
                  .fill(index.isMultiple(of: 2) ? Color.white : Color(white: 0.75))
                  .offset(y: CGFloat(5 - index) * 1.5)
              }
              .background {
                if wide {
                  RoundedRectangle(cornerRadius: cornerRadius, style: .circular).inset(by: -6)
                    .fill(Color(red: 0.14, green: 0.33, blue: 0.59))
                }
              }
              .shadow(color: .black.opacity(0.24), radius: 12, y: 9)
            }
          }
          .overlay(alignment: .topLeading) {
            backButton(pages)
              .padding(buttonInset)
              .padding(.top, topInset)
              .padding(.leading, safeArea.leading)
          }
          .onGeometryChange(for: StickerBookLayout.self) { geometry in
            StickerBookLayout(bounds: geometry.frame(in: .named("stickerBook")), spread: wide, insets: insets)
          } action: { book = $0 }
          .position(x: space.size.width / 2, y: space.size.height / 2)
        }
      }
      .padding(fullScreen ? EdgeInsets() : EdgeInsets(top: 18, leading: 20, bottom: 24, trailing: 20))
      .ignoresSafeArea(.container, edges: fullScreen ? .all : [])
      .background {
        shortcut(forward: false)
        shortcut(forward: true)
      }
      .accessibilityScrollAction { edge in
        if edge == .trailing { turn(forward: true) }
        if edge == .leading { turn(forward: false) }
      }
      .onAppear { playback.pages = visible }
      .onChange(of: visible) { playback.pages = visible }
      .onChange(of: pages.label) {
        guard sharing.item == nil else { return }
        UIAccessibility.post(notification: .pageScrolled, argument: pages.label)
      }
      .onChange(of: pages) {
        page = pages.selection
        sharing.request = nil
      }
    }
    .interactionSounds(visible: sharing.item == nil)
    .coordinateSpace(name: "stickerBook")
    .background(StickerSurface())
    // The paper is light in dark mode too, and the system colors the clock by the screen's style. In light
    // mode the book asks for no style. After a light style the clock would stay black over Settings for a second.
    .preferredColorScheme(staysLight ? .light : nil)
    .onChange(of: clockOnPaper && colorScheme == .dark, initial: true) { _, isDark in
      if isDark { staysLight = true }
    }
    .overlay {
      StickerShredderOverlay(view: shredder,
        enabled: !turning && scenePhase == .active && sharing.item == nil && sharing.request == nil && pending == nil,
        remove: shred)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .ignoresSafeArea()
    }
    .disabled(sharing.request != nil)
    .overlay {
      if sharing.request != nil {
        HStack {
          ProgressView()
          Button("Cancel") { sharing.request = nil }
            .frame(minHeight: 44)
        }
        .padding(.horizontal, 18)
        .background(.regularMaterial, in: Capsule())
      }
    }
    .task(id: sharing.request?.id) {
      if let request = sharing.request { await prepareShare(request) }
    }
    .onChange(of: book) {
      shredder.reset()
      sharing.request = nil
    }
    .onChange(of: turning) {
      if turning {
        shredder.reset()
        sharing.request = nil
      }
    }
    .onChange(of: reduceMotion) { shredder.reset() }
    .onDisappear {
      shredder.reset()
      sharing.request = nil
      playback.pages = 0..<0
    }
    .task(id: reloadID) { await load() }
    .onReceive(NotificationCenter.default.publisher(for: .stickerCollectionDidChange)) { _ in reload() }
    .onChange(of: scenePhase) {
      if scenePhase == .active { reload() }
      else {
        shredder.reset()
        sharing.request = nil
      }
    }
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
    ), presenting: pending) { item in
      Button("Delete", role: .destructive) { _ = delete(item) }
      Button("Cancel", role: .cancel) {}
    } message: { item in
      let sticker = item.sticker
      let detail = String(localized: "Removing a sticker from this device won’t change your drawing or sent messages.")
      Text(verbatim: "\(sticker.label) · \(status(for: sticker))\n\n\(detail)")
    }
    .alert("Couldn’t remove sticker.", isPresented: $removalFailed) {
      Button("Done", role: .cancel, action: reload)
    }
  }

  private func shred(_ item: StickerBookItem) -> Bool {
    guard let pack, !posters.isRemoved(item),
      let index = pack.savedStickers.firstIndex(where: { $0.filename == item.sticker.filename })
    else { return false }
    let pages = pages(spread: book.spread)
    guard (pages.first..<(pages.first + pages.stride)).contains(index / StickerPages.capacity) else { return false }
    return delete(item)
  }

  private func delete(_ item: StickerBookItem) -> Bool {
    guard let collection, let pack else { return false }
    do {
      try posters.remove(item, from: collection, in: pack)
      return true
    } catch {
      removalFailed = true
      reload()
      return false
    }
  }

  private func turn(forward: Bool) {
    let pages = pages(spread: book.spread)
    guard !shredder.busy, sharing.item == nil, sharing.request == nil, pending == nil,
      let target = pages.target(forward: forward, turning: turning)
    else { return }
    Sound.play(.pageFast)
    page = target
  }

  private func shortcut(forward: Bool) -> some View {
    Button { turn(forward: forward) } label: { EmptyView() }
      .keyboardShortcut(forward ? .rightArrow : .leftArrow, modifiers: [])
      .accessibilityHidden(true)
  }

  private func backButton(_ pages: StickerPages) -> some View {
    Button { dismiss() } label: {
      Image(systemName: "chevron.backward")
        .font(.system(size: 19, weight: .medium))
        .frame(width: buttonSide, height: buttonSide)
        .background(.regularMaterial, in: Circle())
        .shadow(color: .black.opacity(0.16), radius: 3, y: 1)
    }
    .buttonStyle(.plain)
    .accessibilityLabel("Done")
    .accessibilityValue(Text(verbatim: "\(String(localized: "Sticker Book")), \(pages.label)"))
    .accessibilityActions {
      if pages.previous != nil {
        Button("Previous page") { turn(forward: false) }
      }
      if pages.next != nil {
        Button("Next page") { turn(forward: true) }
      }
    }
    .keyboardShortcut(.cancelAction)
  }

  private func paper(_ index: Int, pages: StickerPages, pack: StickerPack, collection: StickerCollection,
    insets: EdgeInsets) -> some View {
    StickerPaper(left: pages.stride == 2 && index.isMultiple(of: 2))
      .overlay {
        GeometryReader { proxy in
          let layout = StickerPageLayout(
            page: CGRect(origin: .zero, size: proxy.size), column: index % pages.stride, stride: pages.stride,
            insets: insets)
          let content = layout.content
          let stickers = pack.savedStickers.dropFirst(index * StickerPages.capacity).prefix(StickerPages.capacity)
          Color.clear
            .contentShape(Rectangle())
            .onTapGesture { point in
              if let forward = pages.edgeTurn(at: point.x, width: content.width, page: index) {
                turn(forward: forward)
              }
            }
            .frame(width: content.width, height: content.height)
            .position(x: content.midX, y: content.midY)
            .accessibilityHidden(true)
          ForEach(Array(stickers.enumerated()), id: \.element.id) { slot, sticker in
            if let revision = pack.revision(for: sticker) {
              tile(StickerBookItem(sticker: sticker, revision: revision), page: index, slot: slot, in: collection)
                .frame(width: layout.side, height: layout.side)
                .rotationEffect(.degrees([-7, 9, -13, 7, -8, 9][slot]))
                .position(layout.center(slot: slot))
            }
          }
          if index < pages.count {
            Text((index + 1).formatted()).font(.system(size: 14, weight: .medium))
              .foregroundStyle(.brown)
              .position(x: content.midX, y: content.minY + content.height * 0.965)
              .accessibilityHidden(true)
          }
        }
      }
  }

  private func status(for sticker: SavedSticker) -> String {
    pack?.isAnimated(sticker) == true ? String(localized: "Animated sticker") : String(localized: "Still sticker")
  }

  private func prepareShare(_ request: StickerBookShare.Request) async {
    defer { if sharing.request?.id == request.id { sharing.request = nil } }
    guard let collection, let pack else { return }
    let sticker = request.sticker
    func current() -> Bool {
      guard !Task.isCancelled, sharing.request?.id == request.id, !turning, pending == nil,
        sharing.item == nil, book == request.layout, !book.bounds.isEmpty,
        let latest = self.pack, latest.savedStickers.indices.contains(request.index),
        latest.savedStickers[request.index].filename == sticker.filename,
        latest.revision(for: sticker) == request.revision
      else { return false }
      let pages = pages(spread: book.spread)
      return (pages.first..<(pages.first + pages.stride)).contains(request.index / StickerPages.capacity)
    }
    guard current() else { return }
    do {
      let item = try await StickerShare.prepare(sticker, from: collection, animated: pack.isAnimated(sticker))
      guard current() else {
        item.finish()
        return
      }
      let values = try collection.url(for: sticker).resourceValues(forKeys: [.contentModificationDateKey])
      guard values.contentModificationDate == request.revision.modified else { throw CocoaError(.fileReadUnknown) }
      page = request.index / StickerPages.capacity
      sharing.item = item
    } catch {
      if current() {
        StickerShare.logFailure(error, at: "prepare")
        shareFailed = true
      }
    }
  }

  private func tile(_ item: StickerBookItem, page: Int, slot: Int, in collection: StickerCollection) -> some View {
    let sticker = item.sticker
    let revision = item.revision
    func confirmDelete() {
      guard !shredder.busy, !posters.isRemoved(item), pack?.revision(for: sticker) == revision else { return }
      pending = item
    }
    func presentShare() {
      guard !shredder.busy, !posters.isRemoved(item), sharing.item == nil, sharing.request == nil, !turning else { return }
      sharing.request = StickerBookShare.Request(sticker: sticker, revision: revision,
        index: page * StickerPages.capacity + slot, layout: book)
    }

    return Button {
      if failedPosters.contains(sticker.id) { confirmDelete() }
      else { presentShare() }
    } label: {
      StickerThumbnail(url: collection.url(for: sticker), item: item, retryID: retryID, cache: posters,
        playback: playback, animated: pack?.isAnimated(sticker) == true, page: page,
        shredder: shredder) { loaded in
        guard pack?.revision(for: sticker) == revision else { return }
        if !loaded {
          failedPosters.insert(sticker.id)
        } else if failedPosters.contains(sticker.id) {
          failedPosters.remove(sticker.id)
        }
      }
      .id(revision)
      .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .opacity(posters.isRemoved(item) ? 0 : 1)
    .disabled(posters.isRemoved(item))
    .accessibilityHidden(posters.isRemoved(item))
    .accessibilityLabel(sticker.label)
    .accessibilityValue(status(for: sticker))
    .accessibilityAction(named: "Share", presentShare)
    .accessibilityAction(named: "Delete", confirmDelete)
    .onKeyPress(.delete) {
      confirmDelete()
      return .handled
    }
  }

  private func reload() {
    sharing.request = nil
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
          pack?.revision(for: sticker) == updated.revision(for: sticker) ? sticker.id : nil
        })
      }
      if pack?.savedStickers.map(\.filename) != updated.savedStickers.map(\.filename)
        || updated.savedStickers.contains(where: { pack?.revision(for: $0) != updated.revision(for: $0) }) {
        if let pack {
          shredder.reflow(from: pack.savedStickers, to: updated.savedStickers, pages: pages(spread: book.spread))
          posters = posters.refreshed(from: pack, to: updated, in: store)
        } else {
          posters = StickerBookPosters()
        }
      }
      pack = updated
      if let pending, updated.revision(for: pending.sticker) != pending.revision {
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
