import SwiftData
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
    case verified(UUID, StickerAccess)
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
    phase == .editing ? live : selection ?? live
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
  mutating func save(_ request: StickerAnimationPreview, trigger: Trigger = .add, image: UIImage, strokeCount: Int? = nil,
                     store: () throws -> StickerCollection, preferences: UserDefaults = .standard,
                     trialEnd: () -> Date? = { nil }, onLimit: () -> Void = {},
                     announce: @MainActor (String) -> Void = { UIAccessibility.post(notification: .announcement, argument: $0) }) {
    let access: StickerAccess
    switch trigger {
    case .add:
      guard phase == .editing, verificationID == nil else { return }
      access = .unresolved
    case let .verified(id, result):
      guard !Task.isCancelled, verificationID == id else { return }
      access = result
    case let .release(point, mouth):
      guard phase == .lifting else { return }
      guard let point, mouth.accepts(point, opened: aperture == .ready) else { cancel(); return }
      access = .unresolved
    }
    if let liftPile, liftPile.contents.status != .loaded || liftPile.contents.revision != liftPile.revision {
      cancel()
      return
    }
    let snapshot = selection ?? request
    guard request.id == snapshot.id else { cancel(); return }
    do {
      let collection = try store()
      let saved = try snapshot.add(image, strokeCount: strokeCount, to: collection,
                                   preferences: preferences) {
        (trialEnd() ?? .distantPast) > .now ? .premium : access
      }
      verificationID = nil
      addition = saved
      modified = try? collection.url(for: saved).resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
      phase = .flying
      failed = false
      announce(String(localized: "Added to Joodle Stickers"))
    } catch let limit as StickerCollection.LimitReached {
      guard !Task.isCancelled else { cancel(); return }
      if limit.access == .free {
        self = StickerInsertion()
        onLimit()
      } else if verificationID != nil {
        self = StickerInsertion()
        failed = true
      } else {
        phase = .editing
        aperture = .closed
        failed = false
        verificationID = UUID()
        selection = snapshot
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
  @Environment(\.modelContext) private var modelContext
  @Environment(\.self) private var environment
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.dynamicTypeSize) private var typeSize
  @Environment(\.scenePhase) private var scenePhase
  @AppStorage("stickerPackVisits") private var visits = 0
  @Environment(\.layoutContext) private var layoutContext
  @Environment(\.horizontalSizeClass) private var horizontalSizeClass
  @Environment(\.layoutDirection) private var direction
  @State private var cue = CGRect.zero
  @State private var tip = StickerTip()
  @State private var hasLifted = false
  @State private var previews: StickerPreviews?
  @State private var animation = StickerAnimationPreview()
  @State private var previewVisible = false
  @State private var showingBook = false
  @State private var paywall: PaywallActions?
  @State private var frame: UIImage?
  @State private var unreadable = false
  @State private var insertion = StickerInsertion()
  @State private var lamp = StickerLamp()
  @State private var origin = CGRect.zero
  @State private var drag: CGPoint?
  @State private var track = StickerCarousel()
  @State private var contents = StickerContents()

  private var visible: Bool { previewVisible && !showingBook && paywall == nil && scenePhase == .active }
  private var active: Bool { visible && insertion.addition == nil }
  private var editing: Bool { active && insertion.phase == .editing && insertion.verificationID == nil }
  private var cueVisible: Bool { previews != nil && editing && !hasLifted && !insertion.failed && contents.status == .loaded && !track.dragging }
  private var finish: StickerFinish { animation.finish }
  private var playbackID: UUID? {
    animation.shouldAutoplay(visible: editing, reduceMotion: reduceMotion, scenePhase: scenePhase) ? animation.id : nil
  }

  private var showsLever: Bool { insertion.controls(animation).showsLever }
  private var lampVisible: Bool { visible && showsLever }
  private var canAdd: Bool { editing && !track.dragging && contents.canInsert && previews != nil }

  static func buttonFill(for theme: ThemeColor) -> Color { theme.color }

  static func foreground(for fill: Color.Resolved) -> Color {
    let luminance = 0.2126 * fill.linearRed + 0.7152 * fill.linearGreen + 0.0722 * fill.linearBlue
    return luminance > 0.179 ? .black : .white
  }

  var body: some View {
    GeometryReader { proxy in
      let windowControlsInset = layoutContext.idiom == .pad ? max(0, 44 - proxy.safeAreaInsets.top) : 0
      let size = CGSize(width: proxy.size.width, height: max(0, proxy.size.height - windowControlsInset))
      let windowOrigin = proxy.frame(in: .global).offsetBy(dx: 0, dy: windowControlsInset).origin
      let tipVisible = tip.fits(available: size.height - 64, visits: visits)
      let insets = EdgeInsets(top: proxy.safeAreaInsets.top + windowControlsInset, leading: 0,
                              bottom: proxy.safeAreaInsets.bottom, trailing: 0)
      let layout = StickerEditorLayout(size: size, regular: horizontalSizeClass == .regular,
                                       eligible: showsLever, tip: tipVisible, windowOrigin: windowOrigin,
                                       padInsets: layoutContext.idiom == .pad ? insets : nil)
      let pouch = layout.pouch
      ZStack {
        header
          .disabled(insertion.addition != nil)
          .padding(.horizontal, 18)
          .position(x: size.width / 2, y: 28)
          .zIndex(layout.vertical && layoutContext.idiom == .pad ? 1 : 0)
        if tipVisible {
          dragTip.position(x: size.width / 2, y: layout.tipY)
        }
        StickerPouch(open: open, moving: visible && !reduceMotion, interactive: editing, contents: contents)
          .frame(width: pouch.width, height: pouch.height)
          .rotationEffect(.degrees(StickerMouth.tilt))
          .position(x: pouch.midX, y: pouch.midY)
          .allowsHitTesting(editing)
        if let previews {
          carousel(previews, layout: layout)
            .id(layout.viewport)
            .frame(width: layout.carousel.width, height: layout.carousel.height)
            .position(x: layout.carousel.midX, y: layout.carousel.midY)
          Text(finish.title)
            .font(.headline).multilineTextAlignment(.center)
            .lineLimit(2).minimumScaleFactor(0.6)
            .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            .background {
              if animation.enabled && showsLever {
                Capsule().fill(.background.opacity(0.88)).padding(.horizontal, -10).padding(.vertical, -4)
              }
            }
            .frame(width: layout.label.width, height: layout.label.height)
            .position(x: layout.label.midX, y: layout.label.midY)
            .accessibilityHidden(true)
          if let image = previews.images[finish] {
            flyingSticker(image, pouch: pouch, side: layout.side)
              .zIndex(insertion.phase == .lifting || insertion.phase == .flying ? 2 : 0)
          }
        } else {
          Group {
            if unreadable { Text("Couldn’t read this drawing.") } else { ProgressView() }
          }
          .frame(width: layout.carousel.width)
          .position(x: layout.carousel.midX, y: layout.carousel.midY)
        }
        if tipVisible, cueVisible, !cue.isEmpty, !origin.isEmpty {
          StickerDragCue(label: cue, pouch: pouch, sticker: origin, wide: layout.vertical, moving: !reduceMotion)
            .zIndex(3)
        }
        StickerSeal(open: open, moving: visible && !reduceMotion, lamp: lamp)
          .frame(width: pouch.width, height: pouch.height)
          .rotationEffect(.degrees(StickerMouth.tilt))
          .position(x: pouch.midX, y: pouch.midY)
          .zIndex(1)
        if showsLever {
          lever
            .id(layout.viewport)
            .frame(width: layout.arm.width, height: layout.arm.height)
            .position(x: layout.arm.midX, y: layout.arm.midY)
            .transition(.offset(x: layout.arm.width + 12))
        }
      }
      .environment(\.layoutDirection, .leftToRight)
      .coordinateSpace(name: "pack")
      .animation(reduceMotion ? nil : .smooth(duration: 0.26), value: showsLever)
      .onChange(of: layout.viewport) { cancel() }
      .padding(.top, windowControlsInset)
    }
    .background(StickerSpill(lamp: lamp))
    .background(StickerSurface(pack: true))
    .task(id: [animation.enabled, lampVisible, reduceMotion]) {
      await lamp.illuminate(powered: animation.enabled, visible: lampVisible, reduceMotion: reduceMotion)
    }
    .fullScreenCover(isPresented: $showingBook) { StickerSettingsView() }
    .sheet(item: Binding(get: { paywall }, set: { next in
      paywall?.dismiss()
      paywall = next
    })) { actions in
      StandalonePaywallView.stickerLimit(actions: actions)
    }
    .interactionSounds(visible: visible)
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
      let access = await StickerAccess.verify()
      guard !Task.isCancelled, active, insertion.verificationID == id else { return }
      save(animation, trigger: .verified(id, access))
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
      if insertion.failed || contents.status == .failed {
        Text("Couldn’t add sticker.")
          .font(.caption).lineLimit(2).minimumScaleFactor(0.7)
        let fill = Self.buttonFill(for: UserPreferences.shared.accentColor)
        Button {
          if insertion.failed { save(animation) } else { contents.invalidate() }
        } label: {
          Text("Retry")
            .font(.headline).lineLimit(1).minimumScaleFactor(0.6)
            .foregroundStyle(Self.foreground(for: fill.resolve(in: environment)))
            .padding(.horizontal, 12).frame(minWidth: 44, minHeight: 44)
            .background(fill, in: Capsule())
            .contentShape(Rectangle())
        }
        .disabled(!canAdd)
        Spacer()
      }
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

  private func previewEdge(for option: StickerFinish) -> Color {
    guard option == .original, let previews else { return .clear }
    return Self.edge(ink: Color(uiColor: source.ink).resolve(in: environment), holdsPhoto: previews.holdsPhoto,
      dark: environment.colorScheme == .dark || (animation.enabled && showsLever))
  }

  static func edge(ink: Color.Resolved, holdsPhoto: Bool, dark: Bool) -> Color {
    guard !holdsPhoto else { return .clear }
    let backing = foreground(for: ink)
    return backing == (dark ? Color.white : Color.black) ? backing : .clear
  }

  private func card(_ option: StickerFinish, previews: StickerPreviews, side: CGFloat) -> some View {
    let edge = previewEdge(for: option)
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
    .shadow(color: edge, radius: 1.2)
    .shadow(color: edge.opacity(0.7), radius: 2)
    .opacity(option != finish || insertion.phase == .editing ? 1 : 0.25)
    .accessibilityHidden(true)
  }

  private func carousel(_ previews: StickerPreviews, layout: StickerEditorLayout) -> some View {
    let vertical = layout.vertical
    let sign: CGFloat = vertical || direction == .rightToLeft ? -1 : 1
    let size = layout.carousel.size
    let length = vertical ? size.height : size.width
    let edge = layout.edge
    let center = max(44, length - edge * 2)
    let mouth = StickerMouth(frame: layout.pouch)
    return ZStack {
      ZStack {
        ForEach(Array(StickerFinish.allCases.enumerated()), id: \.element) { index, option in
          let distance = StickerCarousel.distance(index, from: track.position)
          let offset = distance * layout.stride * sign
          card(option, previews: previews, side: layout.side)
            .scaleEffect(1 - min(abs(distance), 1) * (1 - StickerEditorLayout.neighborScale))
            .offset(x: vertical ? 0 : offset, y: vertical ? offset : 0)
        }
      }
      .frame(width: size.width, height: size.height)
      .mask {
        if vertical && layoutContext.idiom != .pad {
          let fade = min(52, edge * 0.5)
          VStack(spacing: 0) {
            LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
              .frame(height: fade)
            Rectangle()
            LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
              .frame(height: fade)
          }
        } else {
          // The next sticker leaves at the edge of the display, also past the Duo's sensor bar.
          Rectangle()
            .padding(.leading, -layoutContext.safeArea.leading)
            .padding(.trailing, -layoutContext.safeArea.trailing)
        }
      }
      .allowsHitTesting(false)
      Color.clear
        .frame(width: vertical ? size.width : center, height: vertical ? center : size.height)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named("pack")) } action: { origin = $0 }
        .focusable()
        .onKeyPress(.return) {
          guard canAdd else { return .ignored }
          save(animation)
          return .handled
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(finish.label)
        .accessibilityHint((insertion.selection ?? animation).addHint)
        .accessibilityAdjustableAction { select(page: track.target + ($0 == .increment ? 1 : -1)) }
        .accessibilityActions {
          if canAdd {
            Button(insertion.failed ? "Retry" : "Add") { save(animation) }
          }
        }
      ForEach([-1, 1], id: \.self) { delta in
        if let page = track.adjacentPage(delta) {
          let offset = CGFloat(delta) * sign * (length - edge) / 2
          Button { select(page: page) } label: {
            Color.clear
              .frame(width: vertical ? size.width : edge, height: vertical ? edge : size.height)
              .contentShape(Rectangle())
          }
          .accessibilityLabel(delta < 0 ? "Previous finish" : "Next finish")
          .accessibilityValue(track.finish(at: page).title)
          .buttonStyle(.plain).disabled(!editing)
          .offset(x: vertical ? 0 : offset, y: vertical ? offset : 0)
        }
      }
    }
    .frame(width: size.width, height: size.height)
    .overlay {
      StickerGesture(layout: layout, tap: { slot in
        if let page = track.adjacentPage(Int(sign) * slot) { select(page: page) }
      }, lift: {
        guard editing else { return }
        track.select(track.target, reduceMotion: true)
        insertion.lift(insertion.selection ?? animation, contents: contents)
        guard insertion.phase == .lifting else { return }
        Sound.play(.peel)
        hasLifted = true
        Haptic.play()
      }, move: { location in
        guard insertion.phase == .lifting else { return }
        drag = location
        hover(mouth.accepts(location, opened: open))
      }, release: { point in
        guard insertion.phase == .lifting else { return }
        guard active else { cancel(); return }
        save(animation, trigger: .release(point, mouth))
      }, swipe: { value in
        guard editing else { return }
        track.track(translation: sign * value, stride: layout.stride)
      }, endSwipe: { velocity in
        guard editing, track.dragging else { return }
        select(page: velocity.map { track.destination(velocity: sign * $0, stride: layout.stride) } ?? track.target)
      })
    }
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

  private var lever: some View {
    StickerLever(animated: Binding(get: { animation.enabled }, set: { [id = animation.id] value in
      guard editing, !track.dragging, animation.id == id else { return }
      insertion = StickerInsertion()
      animation.enabled = value
    }), lamp: lamp, moving: editing && !track.dragging && animation.eligibility != nil)
    .id(animation.id)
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

  private func hover(_ approaching: Bool) {
    guard approaching != open else { return }
    let id = UUID()
    withAnimation(reduceMotion ? nil : .smooth(duration: 0.17), completionCriteria: .removed) {
      insertion.hover(approaching, reduceMotion: reduceMotion, id: id)
      if approaching { Sound.play(.pack) }
      contents.setOpen(approaching, reduceMotion: reduceMotion)
    } completion: {
      if approaching { insertion.opened(id) }
    }
  }

  private var open: Bool { contents.open }

  private func flyingSticker(_ image: UIImage, pouch: CGRect, side: CGFloat) -> some View {
    let mouth = StickerMouth(frame: pouch)
    let resting = CGPoint(x: origin.midX, y: origin.midY)
    let point: CGPoint = switch insertion.phase {
    case .editing: resting
    case .lifting: drag ?? resting
    case .flying: mouth.center()
    case .inserting: mouth.position(StickerSimulation.deposit)
    }
    let side = open ? pouch.width * contents.incomingWidth : side
    let edge = previewEdge(for: finish)
    return Image(uiImage: image).resizable().scaledToFit()
      .frame(width: side, height: side)
      .shadow(color: .black.opacity(0.3), radius: open ? 3 : 8, y: open ? 3 : 7)
      .shadow(color: edge, radius: 1.2)
      .shadow(color: edge.opacity(0.7), radius: 2)
      .rotationEffect(.degrees(open ? StickerMouth.tilt + StickerSimulation.depositAngle : 7))
      .position(point)
      .opacity(insertion.phase == .editing ? 0 : 1)
      .accessibilityHidden(true).allowsHitTesting(false)
  }

  private func cancel() {
    if let saved = insertion.addition {
      drag = nil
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
    if case .add = trigger, !contents.canInsert { return }
    let loaded = contents.status == .loaded
    var next = insertion
    next.save(request, trigger: trigger, image: image, strokeCount: previews.strokeCount,
              store: { try StickerCollection() }, trialEnd: { GracePeriodManager.shared.activeTrialEnd },
              onLimit: { paywall = PaywallActions() })
    if let saved = next.addition {
      contents.didSave(loaded: loaded)
      if reduceMotion || !loaded {
        drag = nil
        insertion = next
        finishDrop(saved.id)
      } else {
        withAnimation(.smooth(duration: 0.24), completionCriteria: .removed) {
          insertion = next
          if !open { Sound.play(.pack) }
          contents.setOpen(true, reduceMotion: reduceMotion)
        } completion: {
          guard insertion.addition?.id == saved.id else { return }
          drop(id: saved.id)
        }
      }
      return
    }
    withAnimation(reduceMotion ? nil : .smooth(duration: 0.22)) {
      insertion = next
      contents.setOpen(false, reduceMotion: reduceMotion)
      drag = nil
    }
    if insertion.failed {
      UIAccessibility.post(notification: .announcement, argument: String(localized: "Couldn’t add sticker."))
    }
  }

  private func drop(id: UUID) {
    withAnimation(.easeIn(duration: 0.2), completionCriteria: .removed) {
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
    if visible { Sound.play(.place) }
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
      let result = try await StickerPreviews.render(source, in: modelContext.container)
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
  private(set) var showsLever = false
  private(set) var eligibility: Eligibility? {
    didSet {
      switch eligibility {
      case .success: showsLever = true
      case .failure:
        showsLever = false
        enabled = false
      case nil: break
      }
    }
  }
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
           preferences: UserDefaults = .standard, access: StickerAccess.Reader = { .unresolved }) throws -> SavedSticker {
    if let selected { return try collection.add(selected, preferences: preferences, access: access) }
    return try collection.add(image, finish: finish, strokeCount: strokeCount,
                              preferences: preferences, access: access)
  }

  func shouldAutoplay(visible: Bool, reduceMotion: Bool, scenePhase: ScenePhase) -> Bool {
    ready && visible && !reduceMotion && scenePhase == .active
  }
}

struct StickerPreviews {
  let strokeCount: Int
  let holdsPhoto: Bool
  let animationDrawing: StickerRenderer.Drawing?
  let images: [StickerFinish: UIImage]
  let foil: UIImage
  let mask: UIImage

  /// Draw all finishes, with the photo this doodle keeps.
  @concurrent
  static func render(_ source: StickerSource, in container: ModelContainer) async throws -> StickerPreviews {
    try await render(source, photo: source.photo(in: container))
  }

  @concurrent
  static func render(_ source: StickerSource, photo: Data?) async throws -> StickerPreviews {
    let drawing = try StickerRenderer.Drawing(source, photo: photo)
    let image: (StickerFinish, CGFloat?) -> UIImage
    let mask: UIImage
    if let picture = drawing.picture {
      image = { picture.image(for: $0, lines: drawing.paths, on: picture.backdrop(for: $0), reflection: $1) }
      mask = StickerPicture.reflectionMask
    } else {
      let renderer = try StickerRenderer(drawing)
      image = { renderer.image(for: $0, reflection: $1) }
      mask = renderer.reflectionMask()
    }
    var images: [StickerFinish: UIImage] = [:]
    for finish in StickerFinish.allCases {
      try Task.checkCancellation()
      images[finish] = image(finish, 0)
    }
    try Task.checkCancellation()
    return StickerPreviews(strokeCount: drawing.paths.count, holdsPhoto: drawing.picture != nil,
                           animationDrawing: drawing.supportsAnimation ? drawing : nil,
                           images: images, foil: image(.shiny, nil), mask: mask)
  }
}
