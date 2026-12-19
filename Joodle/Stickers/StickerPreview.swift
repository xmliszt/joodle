import SwiftUI

struct StickerTip {
  private(set) var shown = false

  func fits(available: CGFloat, visits: Int) -> Bool {
    (shown || visits < 3) && available >= 280
  }

  mutating func present(visible: Bool, visits: Int) -> Int {
    guard visible, !shown, visits < 3 else { return visits }
    shown = true
    return visits + 1
  }
}

struct StickerInsertion {
  enum Trigger {
    case add
    case verified(UUID)
    case release(CGPoint?, StickerMouth)
  }

  enum Aperture: Equatable {
    case closed, opening(UUID), ready
  }

  private(set) var aperture = Aperture.closed
  private var liftPile: (contents: StickerContents, revision: Int)?

  mutating func hover(_ approaching: Bool, reduceMotion: Bool, id: UUID = UUID()) {
    guard phase == .lifting else { return }
    aperture = approaching ? (reduceMotion ? .ready : .opening(id)) : .closed
  }

  mutating func opened(_ id: UUID) {
    guard phase == .lifting, aperture == .opening(id) else { return }
    aperture = .ready
  }

  enum Phase { case editing, lifting, flying, inserting }
  private(set) var phase = Phase.editing
  private(set) var addition: SavedSticker?
  private(set) var modified: Date?
  private(set) var verificationID: UUID?
  private(set) var failed = false
  private(set) var selection: StickerAnimationPreview?

  func controls(_ live: StickerAnimationPreview) -> StickerAnimationPreview {
    phase == .lifting ? selection ?? live : live
  }

  mutating func lift(_ request: StickerAnimationPreview, contents: StickerContents? = nil) {
    guard phase == .editing, verificationID == nil else { return }
    if let contents {
      guard contents.status == .loaded else { return }
      liftPile = (contents, contents.revision)
    }
    selection = request
    phase = .lifting
  }

  mutating func cancel() {
    guard phase == .lifting || verificationID != nil else { return }
    self = StickerInsertion()
  }

  @MainActor
  static func verifyAccess() async {
    let manager = SubscriptionManager.shared
    if !manager.hasPremiumAccess, !manager.isRefreshing {
      await manager.verifySubscriptionForAccess()
    }
    while !Task.isCancelled, manager.isRefreshing, !manager.hasPremiumAccess {
      try? await Task.sleep(for: .milliseconds(100))
    }
  }

  mutating func timeOut(_ id: UUID) {
    guard verificationID == id else { return }
    verificationID = nil
    failed = true
  }

  @MainActor
  mutating func save(_ request: StickerAnimationPreview, trigger: Trigger = .add, image: UIImage, strokeCount: Int? = nil,
                     store: () throws -> StickerCollection, preferences: UserDefaults = .standard,
                     hasPremiumAccess: Bool? = nil, onLimit: () -> Void = {},
                     announce: @MainActor (String) -> Void = { UIAccessibility.post(notification: .announcement, argument: $0) }) {
    switch trigger {
    case .add:
      guard phase == .editing, verificationID == nil else { return }
    case let .verified(id):
      guard verificationID == id else { return }
    case let .release(point, mouth):
      guard phase == .lifting else { return }
      if let liftPile, liftPile.contents.status != .loaded || liftPile.contents.revision != liftPile.revision {
        cancel()
        return
      }
      guard aperture == .ready, let point, mouth.contains(point) else { cancel(); return }
    }
    let snapshot = selection ?? request
    guard request.id == snapshot.id else { cancel(); return }
    do {
      let collection = try store()
      let saved = try snapshot.add(image, strokeCount: strokeCount, to: collection,
                                   preferences: preferences, hasPremiumAccess: hasPremiumAccess)
      verificationID = nil
      addition = saved
      modified = try? collection.url(for: saved).resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
      phase = phase == .lifting ? .inserting : .flying
      failed = false
      announce(String(localized: "Added to Joodle Stickers"))
    } catch is StickerCollection.LimitReached {
      let needsVerification = verificationID == nil
      self = StickerInsertion()
      if needsVerification {
        verificationID = UUID()
        selection = snapshot
      } else {
        onLimit()
      }
    } catch {
      self = StickerInsertion()
      failed = true
      selection = snapshot
    }
  }

  mutating func insert() {
    guard phase == .flying else { return }
    phase = .inserting
  }

  mutating func finish() -> SavedSticker? {
    guard let addition else { return nil }
    self = StickerInsertion()
    return addition
  }
}

struct StickerPreview: View {
  let source: StickerSource

  @Environment(\.dismiss) private var dismiss
  @Environment(\.self) private var environment
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.dynamicTypeSize) private var typeSize
  @Environment(\.scenePhase) private var scenePhase
  @AppStorage("stickerPackVisits") private var visits = 0
  @Environment(\.layoutContext) private var layoutContext
  @State private var cue = CGRect.zero
  @State private var tip = StickerTip()
  @State private var hasLifted = false
  @State private var previews: StickerPreviews?
  @State private var animation = StickerAnimationPreview()
  @State private var previewVisible = false
  @State private var showingBook = false
  @State private var showingPaywall = false
  @State private var frame: UIImage?
  @State private var unreadable = false
  @State private var insertion = StickerInsertion()
  @State private var restingPouch = CGRect.zero
  @State private var origin = CGRect.zero
  @State private var drag: CGPoint?
  @State private var track = StickerCarousel()
  @State private var contents = StickerContents()

  private var visible: Bool { previewVisible && !showingBook && !showingPaywall && scenePhase == .active }
  private var active: Bool { visible && insertion.addition == nil }
  private var editing: Bool { active && insertion.phase == .editing && insertion.verificationID == nil }
  private var cueVisible: Bool { previews != nil && editing && !hasLifted && !insertion.failed && !track.dragging }
  private var finish: StickerFinish { animation.finish }
  private var playbackID: UUID? {
    animation.shouldAutoplay(visible: editing, reduceMotion: reduceMotion, scenePhase: scenePhase) ? animation.id : nil
  }

  private let sheetCornerRadius: CGFloat = 32
  private let addButtonInset: CGFloat = 12

  static func buttonFill(for theme: ThemeColor) -> Color { theme.color }

  static func foreground(for fill: Color.Resolved, largeText: Bool = false) -> Color {
    let luminance = 0.2126 * fill.linearRed + 0.7152 * fill.linearGreen + 0.0722 * fill.linearBlue
    if largeText, 1.05 / (luminance + 0.05) >= 3 { return .white }
    return luminance > 0.179 ? .black : .white
  }

  var body: some View {
    GeometryReader { proxy in
      let size = proxy.size
      let wide = size.width > size.height && (size.width >= 560 || layoutContext.verticalSizeClass == .compact)
      let layout = wide ? AnyLayout(HStackLayout(spacing: 20)) : AnyLayout(VStackLayout(spacing: 6))
      let available = max(200, size.height - 64)
      let tipVisible = tip.fits(available: available, visits: visits)
      let editorHeight = min(600, wide ? available - (tipVisible ? 42 : 0) : max(min(306, available * 0.71), available * 0.53))
      ZStack {
        VStack(spacing: 8) {
          header
            .disabled(insertion.addition != nil)
            .padding(.horizontal, 6)
          if wide && tipVisible { dragTip }
          layout {
            VStack(spacing: 3) {
              Color.clear
                .overlay {
                  Color.clear.aspectRatio(StickerFootprint.pouchAspect, contentMode: .fit)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("pack")) } action: { restingPouch = $0.offsetBy(dx: 0, dy: -10) }
                    .padding(6)
                }
              if !wide && tipVisible { dragTip }
            }
            .frame(maxWidth: 550)
            editor
              .frame(maxWidth: wide ? 560 : 530)
              .frame(height: editorHeight)
              .background(.background, in: RoundedRectangle(cornerRadius: sheetCornerRadius))
              .clipShape(.rect(cornerRadius: sheetCornerRadius))
              .shadow(color: .black.opacity(0.18), radius: 18, y: 8)
          }
          .frame(maxWidth: 1140, maxHeight: .infinity)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        StickerPouch(open: open, moving: visible && !reduceMotion, interactive: editing, contents: contents)
          .frame(width: pouch.width, height: pouch.height)
          .rotationEffect(.degrees(StickerMouth.tilt))
          .position(x: pouch.midX, y: pouch.midY)
          .allowsHitTesting(editing)
        if tipVisible, cueVisible, !cue.isEmpty, !origin.isEmpty, !pouch.isEmpty {
          StickerDragCue(label: cue, pouch: pouch, sticker: origin, wide: wide, moving: !reduceMotion)
            .zIndex(3)
        }
        if let image = previews?.images[finish] {
          flyingSticker(image)
            .zIndex(insertion.phase == .lifting && !open ? 2 : 0)
        }
        StickerSeal(open: open, moving: visible && !reduceMotion)
          .frame(width: pouch.width, height: pouch.height)
          .rotationEffect(.degrees(StickerMouth.tilt))
          .position(x: pouch.midX, y: pouch.midY)
          .zIndex(1)
      }
      .coordinateSpace(name: "pack")
      .onChange(of: size) { cancel() }
    }
    .background(StickerSurface(pack: true))
    .fullScreenCover(isPresented: $showingBook) { StickerSettingsView() }
    .sheet(isPresented: $showingPaywall) { StandalonePaywallView(source: "sticker_limit") }
    .onAppear { previewVisible = true }
    .onDisappear { previewVisible = false; cancel() }
    .onChange(of: scenePhase) {
      if scenePhase != .active { cancel() }
    }
    .onChange(of: reduceMotion) { cancel() }
    .onChange(of: typeSize) { cancel() }
    .onReceive(NotificationCenter.default.publisher(for: .stickerCollectionDidChange)) { _ in contents.invalidate() }
    .onChange(of: contents.revision) {
      if insertion.phase == .lifting { cancel() }
    }
    .onChange(of: visible) { if !visible { contents.invalidate() } }
    .task(id: editing ? contents.revision : nil) {
      guard editing else { return }
      await contents.reload(reduceMotion: reduceMotion)
    }
    .task(id: insertion.verificationID) { [id = insertion.verificationID] in
      guard let id else { return }
      await StickerInsertion.verifyAccess()
      guard !Task.isCancelled, insertion.verificationID == id, let request = insertion.selection else { return }
      save(request, trigger: .verified(id))
    }
    .task(id: insertion.verificationID) { [id = insertion.verificationID] in
      guard let id else { return }
      try? await Task.sleep(for: .seconds(8))
      guard !Task.isCancelled, insertion.verificationID == id else { return }
      insertion.timeOut(id)
      UIAccessibility.post(notification: .announcement, argument: String(localized: "Couldn’t add sticker."))
    }
    .task(id: active) { if active && previews == nil { await prepare() } }
    .task(id: visible && previews != nil ? animation.id : nil, priority: .utility) { [request = animation] in
      guard visible, let previews, request.eligibility == nil else { return }
      let result = await request.check(previews.animationDrawing)
      animation.complete(result, for: request.id)
    }
    .task(id: playbackID) { [id = playbackID] in
      guard let id, let result = animation.selected, let playback = StickerAnimation.Playback(result) else {
        frame = nil
        return
      }
      let clock = ContinuousClock()
      while !Task.isCancelled {
        var deadline: ContinuousClock.Instant?
        for index in 0..<result.frameCount {
          guard let image = await playback.frame(at: index) else {
            if !Task.isCancelled, playbackID == id { frame = nil }
            return
          }
          if let deadline { try? await clock.sleep(until: deadline) }
          guard !Task.isCancelled, playbackID == id else { return }
          frame = image
          deadline = result.nextFrameDeadline(after: index, scheduled: deadline, now: clock.now)
        }
        if let deadline { try? await clock.sleep(until: deadline) }
      }
    }
  }

  private var header: some View {
    HStack {
      Button { cancel(); dismiss() } label: {
        Image(systemName: "xmark")
          .frame(width: 44, height: 44)
          .background(.background.opacity(0.86), in: Circle())
      }
      .accessibilityLabel("Cancel")
      .keyboardShortcut(.cancelAction)
      Spacer()
      Button {
        cancel()
        showingBook = true
      } label: {
        Image(systemName: "book")
          .frame(width: 44, height: 44)
          .background(.background.opacity(0.86), in: Circle())
      }
      .accessibilityLabel("Sticker Book")
      .disabled(!editing)
    }
    .font(.system(size: 19, weight: .medium))
    .buttonStyle(.plain)
  }

  private var dragTip: some View {
    Text("Hold and drag to the pack")
      .font(.custom("BradleyHandITCTT-Bold", size: 17))
      .dynamicTypeSize(...DynamicTypeSize.xxLarge)
      .lineLimit(1).minimumScaleFactor(0.6)
      .frame(height: 34)
      .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("pack")) } action: { cue = $0 }
      .rotationEffect(.degrees(-3))
      .padding(.horizontal, 46)
      .opacity(cueVisible ? 0.8 : 0)
      .accessibilityHidden(!cueVisible)
      .onChange(of: cueVisible, initial: true) {
        visits = tip.present(visible: cueVisible, visits: visits)
      }
  }

  private var editor: some View {
    VStack(spacing: 2) {
      HStack {
        Spacer()
        let theme = UserPreferences.shared.accentColor
        let fill = Self.buttonFill(for: theme)
        Button { [request = animation] in save(request) } label: {
          AddLabel(retry: insertion.failed, theme: theme, fill: fill)
            .padding(.horizontal, 20)
            .frame(minWidth: 80, minHeight: 44)
            .background(fill, in: RoundedRectangle(cornerRadius: sheetCornerRadius - addButtonInset))
        }
        .accessibilityHint((insertion.selection ?? animation).addHint)
        .id(animation.ready)
        .disabled(!editing || previews == nil || !contents.canInsert)
        .allowsHitTesting(!track.dragging)
      }
      .padding(.trailing, addButtonInset)
      .padding(.top, addButtonInset)
      if insertion.failed {
        Text("Couldn’t add sticker.")
          .font(.caption).minimumScaleFactor(0.65)
      }
      if let previews {
        carousel(previews)
        picker.disabled(!editing).allowsHitTesting(!track.dragging)
        Divider().padding(.horizontal, 20)
        controls(previews).disabled(!editing).allowsHitTesting(!track.dragging)
          .frame(height: 62)
          .padding(.horizontal, 8)
      } else {
        Spacer()
        if unreadable { Text("Couldn’t read this drawing.") } else { ProgressView() }
        Spacer()
      }
    }
    .padding(.bottom, 10)
    .multilineTextAlignment(.center)
    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
  }

  struct AddLabel: View {
    let retry: Bool
    let theme: ThemeColor
    let fill: Color

    @Environment(\.self) private var environment
    @ScaledMetric(relativeTo: .headline) private var size: CGFloat = 19

    var body: some View {
      let resolvedFill = fill.resolve(in: environment)
      let title = Text(retry ? "Retry" : "Add")
      let whiteAdd = !retry && theme == .rainbow && environment.colorScheme == .light
      let pointSize = whiteAdd ? max(19, size) : size
      let largeOrangeLabel = pointSize >= 19 && environment.colorScheme == .light
        && (theme == .orange || theme == .rainbow)
      ViewThatFits(in: .horizontal) {
        title
          .font(.system(size: pointSize, weight: .bold))
          .fixedSize(horizontal: true, vertical: false)
          .foregroundStyle(StickerPreview.foreground(for: resolvedFill, largeText: largeOrangeLabel))
        if whiteAdd {
          title
            .font(.system(size: 19, weight: .bold))
            .fixedSize(horizontal: false, vertical: true)
            .foregroundStyle(.white)
        } else {
          title
            .font(.headline).lineLimit(1).minimumScaleFactor(0.6)
            .foregroundStyle(StickerPreview.foreground(for: resolvedFill))
        }
      }
    }
  }

  private func card(_ option: StickerFinish, previews: StickerPreviews, side: CGFloat) -> some View {
    let backing = Self.foreground(for: Color(uiColor: source.ink).resolve(in: environment))
    let outline = option == .original && backing == (environment.colorScheme == .light ? Color.black : Color.white)
    return Group {
      if option == finish, playbackID != nil, let frame {
        Image(uiImage: frame).resizable().scaledToFit()
      } else if option == .shiny && editing && !reduceMotion {
        ShinyPreview(foil: previews.foil, mask: previews.mask)
      } else if let image = previews.images[option] {
        Image(uiImage: image).resizable().scaledToFit()
      }
    }
    .frame(width: side, height: side)
    .rotationEffect(.degrees(-5))
    .shadow(color: .black.opacity(0.26), radius: 5, y: 5)
    .shadow(color: outline ? backing : .clear, radius: 1.2)
    .shadow(color: outline ? backing.opacity(0.7) : .clear, radius: 2)
    .opacity(option != finish || insertion.phase == .editing ? 1 : 0.25)
    .accessibilityHidden(true)
  }

  private func carousel(_ previews: StickerPreviews) -> some View {
    GeometryReader { proxy in
      let w = proxy.size.width
      let side = min(proxy.size.height, w * 0.58)
      let stride = max(1, w * 0.5)
      let centerWidth = w * 0.58
      let edgeWidth = (w - centerWidth) / 2
      ZStack {
        ForEach(Array(StickerFinish.allCases.enumerated()), id: \.element) { index, option in
          let distance = StickerCarousel.distance(index, from: track.position)
          card(option, previews: previews, side: side)
            .scaleEffect(1 - min(abs(distance), 1) * 0.37)
            .offset(x: distance * stride)
            .allowsHitTesting(false)
        }
        Color.clear
          .frame(width: centerWidth, height: proxy.size.height)
          .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("pack")) } action: { origin = $0 }
          .overlay {
            StickerGesture(lift: {
              guard editing, !track.dragging else { return }
              insertion.lift(insertion.selection ?? animation, contents: contents)
              guard insertion.phase == .lifting else { return }
              hasLifted = true
              Haptic.play()
            }, move: { point in
              guard insertion.phase == .lifting else { return }
              let location = position(point)
              drag = location
              hover(mouth.approaches(location))
            }, release: { point in
              guard insertion.phase == .lifting else { return }
              guard active else { cancel(); return }
              save(animation, trigger: .release(point.map(position), mouth))
            }, swipe: { value in
              guard editing else { return }
              track.track(translation: value, stride: stride)
            }, endSwipe: { velocity in
              guard editing, track.dragging else { return }
              select(page: velocity.map { track.destination(velocity: $0, stride: stride) } ?? track.target)
            })
          }
          .accessibilityElement(children: .ignore)
          .accessibilityLabel(finish.label)
          .accessibilityAdjustableAction { select(page: track.target + ($0 == .increment ? 1 : -1)) }
        ForEach([-1, 1], id: \.self) { delta in
          if let page = track.adjacentPage(delta) {
            Button { select(page: page) } label: {
              Color.clear
                .frame(width: edgeWidth, height: max(44, side * 0.72))
                .contentShape(Rectangle())
            }
            .accessibilityLabel(delta < 0 ? "Previous finish" : "Next finish")
            .accessibilityValue(track.finish(at: page).title)
            .buttonStyle(.plain).disabled(!editing)
            .offset(x: CGFloat(delta) * (w - edgeWidth) / 2)
          }
        }
      }
      .frame(width: w, height: proxy.size.height)
      .clipped()
      .task(id: track.dragging ? nil : track.transition) {
        guard !track.dragging, track.position != CGFloat(track.target) else { return }
        let start = CACurrentMediaTime()
        let origin = track.position
        while !Task.isCancelled && !track.dragging && track.position != CGFloat(track.target) {
          track.settle(from: origin, fraction: (CACurrentMediaTime() - start) / 0.25)
          try? await Task.sleep(for: .milliseconds(16))
        }
      }
    }
  }

  @ViewBuilder private var picker: some View {
    if typeSize.isAccessibilitySize {
      Menu {
        ForEach(StickerFinish.allCases, id: \.self) { option in
          Button(option.title) { select(option) }
        }
      } label: {
        Label(finish.title, systemImage: "chevron.up.chevron.down").foregroundStyle(.primary)
          .lineLimit(1).minimumScaleFactor(0.6).frame(minHeight: 44)
      }
    } else {
      HStack(spacing: 0) {
        ForEach(StickerFinish.allCases, id: \.self) { option in
          Button { select(option) } label: {
            Text(option.title)
              .font(.subheadline.weight(option == finish ? .bold : .medium)).lineLimit(1).minimumScaleFactor(0.55)
              .foregroundStyle(option == finish ? Color.primary : .secondary)
              .frame(maxWidth: .infinity, minHeight: 36)
              .frame(minHeight: 44).contentShape(Rectangle())
          }
          .buttonStyle(.plain)
          .accessibilityAddTraits(finish == option ? .isSelected : [])
        }
      }
      .background {
        GeometryReader { proxy in
          let width = proxy.size.width / CGFloat(StickerFinish.allCases.count)
          let x = width * track.pillPosition
          ForEach(0..<2) { copy in
            Capsule().fill(Color.appAccent.opacity(0.14))
              .frame(width: width, height: 36)
              .offset(x: x - CGFloat(copy) * proxy.size.width, y: (proxy.size.height - 36) / 2)
          }
        }
        .clipped()
      }
      .padding(.horizontal, 10)
    }
  }

  @ViewBuilder
  private func controls(_ previews: StickerPreviews) -> some View {
    switch insertion.controls(animation).eligibility {
    case nil, .failure:
      Color.clear.accessibilityHidden(true)
    case .success:
      if let image = previews.images[.original] {
        StickerLever(animated: Binding(get: { animation.enabled }, set: { [id = animation.id] value in
          guard editing, !track.dragging, animation.id == id else { return }
          insertion = StickerInsertion()
          animation.enabled = value
        }), image: image, moving: editing && !track.dragging)
        .id(animation.id)
      }
    }
  }

  private func select(_ option: StickerFinish) {
    guard !track.dragging, let index = StickerFinish.allCases.firstIndex(of: option) else { return }
    let delta = StickerCarousel.distance(index, from: CGFloat(track.target))
    select(page: track.target + Int(delta))
  }

  private func select(page: Int) {
    guard editing else { return }
    track.select(page, reduceMotion: reduceMotion)
    let option = track.finish(at: page)
    guard option != finish else { return }
    insertion = StickerInsertion()
    frame = nil
    animation.select(option)
    Haptic.play()
  }

  private var pouch: CGRect {
    insertion.phase == .editing ? restingPouch : StickerMouth.dropFrame(restingPouch)
  }

  private func hover(_ approaching: Bool) {
    guard approaching != open else { return }
    let id = UUID()
    withAnimation(reduceMotion ? nil : .smooth(duration: 0.17), completionCriteria: .removed) {
      insertion.hover(approaching, reduceMotion: reduceMotion, id: id)
      contents.setOpen(approaching, reduceMotion: reduceMotion)
    } completion: {
      if approaching { insertion.opened(id) }
    }
  }

  private var mouth: StickerMouth { StickerMouth(frame: pouch) }

  private var open: Bool { contents.open }

  private func position(_ point: CGPoint) -> CGPoint {
    CGPoint(x: point.x + origin.minX, y: point.y + origin.minY)
  }

  private func flyingSticker(_ image: UIImage) -> some View {
    let resting = CGPoint(x: origin.midX, y: origin.midY)
    let point: CGPoint = switch insertion.phase {
    case .editing: resting
    case .lifting: drag ?? resting
    case .flying: mouth.center()
    case .inserting: mouth.position(StickerSimulation.deposit)
    }
    let side = open ? pouch.width * contents.incomingWidth : min(origin.width, origin.height) * 1.06
    return Image(uiImage: image).resizable().scaledToFit()
      .frame(width: side, height: side)
      .shadow(color: .black.opacity(0.3), radius: open ? 3 : 8, y: open ? 3 : 7)
      .rotationEffect(.degrees(open ? StickerMouth.tilt + StickerSimulation.depositAngle : 7))
      .position(point)
      .opacity(insertion.phase == .editing ? 0 : 1)
      .accessibilityHidden(true).allowsHitTesting(false)
  }

  private func cancel() {
    if let saved = insertion.addition {
      finishDrop(saved.id)
      return
    }
    withAnimation(reduceMotion ? nil : .smooth(duration: 0.22)) {
      insertion.cancel()
      contents.setOpen(false, reduceMotion: reduceMotion)
      drag = nil
      track.select(track.target, reduceMotion: true)
    }
  }

  private func save(_ request: StickerAnimationPreview, trigger: StickerInsertion.Trigger = .add) {
    guard active, !track.dragging, request.id == animation.id, let previews,
          let image = previews.images[request.finish] else { return }
    let snapshot = insertion.selection ?? request
    if case .add = trigger, !contents.canInsert { return }
    let loaded = contents.status == .loaded
    var next = insertion
    next.save(snapshot, trigger: trigger, image: image, strokeCount: previews.strokeCount,
              store: { try StickerCollection() }, onLimit: { showingPaywall = true })
    if let saved = next.addition {
      contents.didSave(loaded: loaded)
      animation.enabled = snapshot.ready
      if reduceMotion || !loaded {
        drag = nil
        insertion = next
        finishDrop(saved.id)
      } else if next.phase == .flying {
        withAnimation(.smooth(duration: 0.24), completionCriteria: .removed) {
          insertion = next
          contents.setOpen(true, reduceMotion: reduceMotion)
        } completion: {
          guard insertion.addition?.id == saved.id else { return }
          drop(insertion, id: saved.id)
        }
      } else {
        drop(next, id: saved.id)
      }
      return
    }
    withAnimation(reduceMotion ? nil : .smooth(duration: 0.22)) {
      insertion = next
      contents.setOpen(false, reduceMotion: reduceMotion)
      drag = nil
    }
    if insertion.failed {
      animation.enabled = snapshot.ready
      UIAccessibility.post(notification: .announcement, argument: String(localized: "Couldn’t add sticker."))
    }
  }

  private func drop(_ next: StickerInsertion, id: UUID) {
    withAnimation(.easeIn(duration: 0.2), completionCriteria: .removed) {
      insertion = next
      insertion.insert()
      drag = nil
    } completion: {
      finishDrop(id)
    }
  }

  private func finishDrop(_ id: UUID) {
    let modified = insertion.modified
    guard insertion.addition?.id == id, let saved = insertion.finish() else { return }
    guard let previews, let image = previews.images[saved.finish],
          let poster = StickerPoster(finish: saved.finish, frameCount: 1, frameAt: { _ in image.cgImage }) else {
      contents.setOpen(false, reduceMotion: reduceMotion)
      return
    }
    let footprint = StickerFootprint(image: image.cgImage, strokeCount: previews.strokeCount)
    contents.deposit(StickerPiece(sticker: saved, modified: modified, poster: poster, footprint: footprint), reduceMotion: reduceMotion)
  }

  @concurrent
  static func loadPile(store: StickerCollection? = nil, preferences: UserDefaults = .standard,
                       reusing pieces: [StickerPiece] = []) async throws -> [StickerPiece] {
    let store = try store ?? StickerCollection()
    let listing = try store.listing()
    let limit = StickerContents.limit
    let cached = Dictionary(uniqueKeysWithValues: pieces.map { ($0.id, $0) })
    var seen = Set<UUID>()
    let options = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                   kCGImageSourceThumbnailMaxPixelSize: 256,
                   kCGImageSourceShouldCacheImmediately: true] as CFDictionary
    var pile: [StickerPiece] = []
    for file in listing.files.prefix(limit * 2) {
      try Task.checkCancellation()
      guard pile.count < limit else { break }
      let sticker = file.sticker
      guard seen.insert(sticker.id).inserted else { continue }
      if let piece = cached[sticker.id], piece.sticker.filename == sticker.filename, piece.modified == file.modified {
        pile.append(piece)
        continue
      }
      guard let source = CGImageSourceCreateWithURL(store.url(for: sticker) as CFURL, nil),
            CGImageSourceGetStatus(source) == .statusComplete else { continue }
      let poster = StickerPoster(finish: sticker.finish, frameCount: CGImageSourceGetCount(source)) { index in
        guard let frame = CGImageSourceCreateThumbnailAtIndex(source, index, options),
              CGImageSourceGetStatusAtIndex(source, index) == .statusComplete else { return nil }
        return frame
      }
      if let poster {
        let footprint = StickerFootprint(image: poster.image.cgImage, strokeCount: sticker.strokeCount(in: preferences))
        pile.append(StickerPiece(sticker: sticker, modified: file.modified, poster: poster, footprint: footprint))
      }
    }
    return pile
  }

  private func prepare() async {
    do {
      let result = try await StickerPreviews.render(source)
      try Task.checkCancellation()
      previews = result
    } catch {
      guard !Task.isCancelled else { return }
      unreadable = true
      UIAccessibility.post(notification: .announcement, argument: String(localized: "Couldn’t read this drawing."))
    }
  }
}

struct StickerAnimationPreview {
  typealias Eligibility = Result<StickerAnimation, StickerAnimation.Failure>

  private(set) var id = UUID()
  private(set) var finish: StickerFinish
  var enabled: Bool
  private(set) var eligibility: Eligibility?
  private var cache: [StickerFinish: Eligibility] = [:]

  init(finish: StickerFinish = .original, enabled: Bool = false) {
    self.finish = finish
    self.enabled = enabled
  }

  mutating func select(_ option: StickerFinish) {
    guard option != finish else { return }
    id = UUID()
    finish = option
    eligibility = cache[finish]
    if case .failure = eligibility { enabled = false }
  }

  func check(_ drawing: StickerRenderer.Drawing?) async -> Eligibility {
    guard let drawing else { return .failure(.tooComplex) }
    do {
      return .success(try await StickerAnimation.render(drawing, finish: finish))
    } catch StickerAnimation.Failure.tooComplex {
      return .failure(.tooComplex)
    } catch StickerAnimation.Failure.noMovement {
      return .failure(.noMovement)
    } catch {
      return .failure(.encoding)
    }
  }

  mutating func complete(_ result: Eligibility, for request: UUID) {
    guard !Task.isCancelled, request == id, eligibility == nil else { return }
    if case .success(let animation) = result, animation.finish != finish { return }
    if case .failure = result { enabled = false }
    eligibility = result
    if case .failure(.encoding) = result { return }
    cache[finish] = result
  }

  var selected: StickerAnimation? {
    guard enabled, case .success(let result) = eligibility else { return nil }
    return result
  }

  var ready: Bool { selected != nil }

  var addHint: LocalizedStringKey {
    ready ? "Adds an animated sticker" : "Adds a still sticker"
  }

  @MainActor
  func add(_ image: UIImage, strokeCount: Int? = nil, to collection: StickerCollection,
           preferences: UserDefaults = .standard, hasPremiumAccess: Bool? = nil) throws -> SavedSticker {
    if let selected { return try collection.add(selected, preferences: preferences, hasPremiumAccess: hasPremiumAccess) }
    return try collection.add(image, finish: finish, strokeCount: strokeCount,
                              preferences: preferences, hasPremiumAccess: hasPremiumAccess)
  }

  func shouldAutoplay(visible: Bool, reduceMotion: Bool, scenePhase: ScenePhase) -> Bool {
    ready && visible && !reduceMotion && scenePhase == .active
  }
}

struct StickerPreviews {
  let strokeCount: Int
  let animationDrawing: StickerRenderer.Drawing?
  let images: [StickerFinish: UIImage]
  let foil: UIImage
  let mask: UIImage

  @concurrent
  static func render(_ source: StickerSource) async throws -> StickerPreviews {
    let drawing = try StickerRenderer.Drawing(source)
    let renderer = try StickerRenderer(drawing)
    var images: [StickerFinish: UIImage] = [:]
    for finish in StickerFinish.allCases {
      try Task.checkCancellation()
      images[finish] = renderer.image(for: finish)
    }
    try Task.checkCancellation()
    return StickerPreviews(strokeCount: drawing.paths.count, animationDrawing: drawing.supportsAnimation ? drawing : nil,
                           images: images, foil: renderer.image(for: .shiny, reflection: nil), mask: renderer.reflectionMask())
  }
}
