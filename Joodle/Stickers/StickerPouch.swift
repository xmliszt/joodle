import SwiftUI

struct StickerPile {
  let gravity: CGPoint

  func availableCenter(count: Int, limits: CGRect, residents: [CGPoint]) -> CGPoint {
    var best = CGPoint.zero
    var clearance: CGFloat = -1
    for index in 0..<count {
      let slot = center(index: index, count: count)
      let x = min(limits.maxX, max(limits.minX, slot.x))
      let y = min(limits.maxY, max(limits.minY, slot.y))
      let nearest = residents.map { hypot(x - $0.x, (y - $0.y) / StickerFootprint.pouchAspect) }.min() ?? .infinity
      if nearest > clearance {
        best = CGPoint(x: x, y: y)
        clearance = nearest
      }
    }
    return best
  }

  func center(index: Int, count: Int) -> UnitPoint {
    if count > 6 {
      let columns = count > 12 ? 4 : 3
      let rows = (count + columns - 1) / columns
      let row = index / columns
      let length = min(columns, count - row * columns)
      let column = index % columns
      let stagger = CGFloat((row * (rows - 1)) % rows) / CGFloat(rows - 1) - 0.5
      let x = (CGFloat(column) + 0.5) / CGFloat(length) + stagger * 0.1
      let y = 0.85 - CGFloat(row) * 0.59 / CGFloat(rows - 1)
      return UnitPoint(x: x, y: y + (column.isMultiple(of: 2) ? -0.02 : 0.02))
    }
    let row = index / 2
    let single = index == count - 1 && count % 2 == 1
    let offset = Double(row) * 0.024
    let x = single ? 0.5 : (index.isMultiple(of: 2) ? 0.28 + offset : 0.72 - offset)
    let y = 0.68 - Double(row) * (count <= 4 ? 0.32 : 0.16)
    let weight = 0.09 + Double(index % 3) * 0.035
    return UnitPoint(x: min(0.755, max(0.245, x + gravity.x * weight)),
                     y: min(0.775, max(0.34, y + gravity.y * weight)))
  }
}

struct StickerMouth {
  let frame: CGRect
  static let tilt = -2.0
  static func dropFrame(_ resting: CGRect) -> CGRect {
    let height: CGFloat = 110
    guard !resting.isEmpty, resting.height < height else { return resting }
    let width = height * 0.85
    return CGRect(x: resting.midX - width / 2, y: resting.minY, width: width, height: height)
  }

  static func rise(height: CGFloat, front: Bool) -> CGFloat {
    let rear = -0.035 * height
    let depth = min(44, height * 0.4)
    return front ? max(depth + rear, 0.16 * height) : rear
  }

  var rear: CGFloat { Self.rise(height: frame.height, front: false) }
  var front: CGFloat { Self.rise(height: frame.height, front: true) }

  static func bow(_ fraction: CGFloat) -> CGFloat {
    4 * fraction * (1 - fraction)
  }

  private func rotate(_ point: CGPoint, by degrees: Double) -> CGPoint {
    point.applying(CGAffineTransform(translationX: frame.midX, y: frame.midY)
      .rotated(by: degrees * .pi / 180)
      .translatedBy(x: -frame.midX, y: -frame.midY))
  }

  func position(_ point: CGPoint) -> CGPoint {
    rotate(CGPoint(x: frame.minX + point.x * frame.width, y: frame.minY + point.y * frame.height), by: Self.tilt)
  }

  func center(at fraction: CGFloat = 0.5) -> CGPoint {
    let depth = (front + rear) / 2 * Self.bow(fraction)
    return rotate(CGPoint(x: frame.minX + fraction * frame.width, y: frame.minY + depth), by: Self.tilt)
  }

  func approaches(_ point: CGPoint) -> Bool {
    let height = max(64, frame.height * 0.25)
    return !frame.isEmpty && CGRect(x: frame.minX, y: frame.minY - height / 2, width: frame.width, height: height * 1.6)
      .contains(rotate(point, by: -Self.tilt))
  }

  func contains(_ point: CGPoint) -> Bool {
    guard !frame.isEmpty else { return false }
    let local = rotate(point, by: -Self.tilt)
    let x = (local.x - frame.minX) / frame.width
    guard x > 0.035, x < 0.965 else { return false }
    let depth = Self.bow(x)
    return local.y > frame.minY + depth * rear && local.y < frame.minY + depth * front
  }
}

struct PouchLip: View, Animatable {
  var separation: CGFloat
  let front: Bool
  var light: CGPoint = .zero

  var animatableData: CGFloat {
    get { separation }
    set { separation = newValue }
  }

  var body: some View {
    GeometryReader { proxy in
      let padding = proxy.size.height * 0.05
      film(size: proxy.size, padding: padding)
        .frame(height: proxy.size.height + padding)
        .offset(y: -padding)
    }
  }

  private func film(size: CGSize, padding: CGFloat) -> some View {
    Canvas { context, _ in
      let w = size.width
      let h = size.height
      let rise = separation * StickerMouth.rise(height: h, front: front)
      func edge(_ y: CGFloat) -> Path {
        Path { path in
          path.move(to: CGPoint(x: 0, y: y))
          path.addQuadCurve(to: CGPoint(x: w, y: y), control: CGPoint(x: w / 2, y: y + 2 * rise * (1 - y / h)))
        }
      }
      let plastic = ShaderLibrary.stickerPlastic(
        .image(Image(decorative: "StickerPlastic")), .float2(size),
        .float(padding), .float(rise), .float2(light), .float(front ? 1 : 0))
      context.fill(Path(CGRect(x: 0, y: 0, width: w, height: h + padding)), with: .shader(plastic))
      context.translateBy(x: 0, y: padding)
      let gloss = GraphicsContext.Shading.linearGradient(
        Gradient(colors: [.white, .white.opacity(0.32), .white, .white.opacity(0.5), .white]),
        startPoint: .zero, endPoint: CGPoint(x: w, y: 0))
      context.stroke(edge(0), with: .color(.blue.opacity(0.16 * separation)), lineWidth: 4)
      context.stroke(edge(0), with: gloss, lineWidth: 2.2)
      context.stroke(edge(h * 0.102), with: .color(.blue.opacity(0.58)), lineWidth: 1.6)
      context.stroke(edge(h * StickerFootprint.seam), with: gloss, lineWidth: 1.4)
      if front {
        var film = edge(0)
        film.addLine(to: CGPoint(x: w, y: h))
        film.addLine(to: CGPoint(x: 0, y: h))
        film.closeSubpath()
        context.fill(film, with: .linearGradient(Gradient(colors: [.white.opacity(0.65 * separation), .clear]),
                                                startPoint: .zero, endPoint: CGPoint(x: 0, y: h * 0.47)))
      }
    }
  }
}

struct StickerPiece: Identifiable {
  var id: UUID { sticker.id }
  let sticker: SavedSticker
  let modified: Date?
  let poster: StickerPoster
  let footprint: StickerFootprint
}

@Observable
final class StickerContents {
  enum Status { case pending, loaded, failed }

  private(set) var status = Status.pending
  private(set) var revision = 0
  private var localSaveRevision: Int?
  private(set) var open = false
  var canInsert: Bool { status != .pending }

  static let limit = 20
  var incomingWidth: CGFloat { StickerFootprint.width(count: min(Self.limit, posters.count + 1)) }
  private(set) var posters: [StickerPiece] = []
  var simulation = StickerSimulation()

  func invalidate() {
    revision += 1
    status = .pending
  }

  func didSave(loaded: Bool) {
    if status != .pending { invalidate() }
    localSaveRevision = loaded ? revision : nil
  }

  @MainActor
  func reload(store: StickerCollection? = nil, reduceMotion: Bool = false) async {
    guard status == .pending else { return }
    let request = revision
    do {
      let cached = request == localSaveRevision ? posters : []
      let pieces = try await StickerPreview.loadPile(store: store, reusing: cached)
      guard !Task.isCancelled, request == revision else { return }
      replace(pieces, reduceMotion: reduceMotion)
      status = .loaded
    } catch {
      guard !Task.isCancelled, request == revision else { return }
      status = .failed
    }
  }

  func setOpen(_ open: Bool, reduceMotion: Bool) {
    guard self.open != open else { return }
    self.open = open
    resize(reduceMotion: reduceMotion)
  }

  func replace(_ pieces: [StickerPiece], dropping: UUID? = nil, reduceMotion: Bool = false) {
    posters = pieces
    resize(dropping: dropping, reduceMotion: reduceMotion)
  }

  private func resize(dropping: UUID? = nil, reduceMotion: Bool) {
    simulation.resize(posters.map { ($0.id, $0.footprint) }, width: open ? incomingWidth : nil,
                      dropping: dropping, reduceMotion: reduceMotion)
  }

  func deposit(_ piece: StickerPiece, reduceMotion: Bool) {
    open = false
    let others = posters.filter { $0.id != piece.id }.prefix(Self.limit - 1)
    replace([piece] + others, dropping: piece.id, reduceMotion: reduceMotion)
  }
}

struct StickerPouch: View {
  let open: Bool
  let moving: Bool
  let interactive: Bool
  let contents: StickerContents
  @GestureState private var dragging = false
  @State private var gravity = CGPoint(x: 0, y: 1)

  private var simulating: Bool {
    moving && !contents.posters.isEmpty && !contents.simulation.isResting(gravity: gravity)
  }

  var body: some View {
    GeometryReader { proxy in
      let w = proxy.size.width
      let h = proxy.size.height
      ZStack {
        RoundedRectangle(cornerRadius: 5)
          .fill(.white.opacity(0.22))
          .shadow(color: .black.opacity(0.35), radius: 12, y: 9)
        ForEach(Array(zip(contents.simulation.bodies, contents.posters).reversed()), id: \.0.id) { body, piece in
          let side = w * body.footprint.width
          Image(uiImage: piece.poster.image)
            .resizable().scaledToFit()
            .frame(width: side, height: side)
            .shadow(color: piece.poster.backing ?? .black.opacity(0.3), radius: 3, y: 3)
            .rotationEffect(.degrees(body.angle))
            .position(x: w * body.center.x, y: h * body.center.y)
        }
      }
      .clipped()
      .shadow(color: .black.opacity(0.13), radius: 7, y: 6)
      .task(id: simulating) {
        guard simulating else { return }
        var last = CACurrentMediaTime()
        while !Task.isCancelled {
          try? await Task.sleep(for: .milliseconds(16))
          guard !Task.isCancelled else { return }
          let now = CACurrentMediaTime()
          feedback(contents.simulation.advance(gravity: gravity, elapsed: now - last))
          last = now
        }
      }
      .overlay {
        PouchLip(separation: open ? 1 : 0, front: false)
          .opacity(open ? 0.95 : 0)
          .animation(moving ? .smooth(duration: 0.17) : nil, value: open)
      }
      .overlay {
        if moving {
          PouchMotion { motion, orientation in
            guard motion.isActive else { return }
            let sample = StickerTilt(x: motion.gravityX, y: motion.gravityY, z: motion.gravityZ)
            let next = sample.gravity(in: orientation)
            if gravity != next { gravity = next }
          }
          .onAppear { MotionManager.shared.startUpdates() }
          .onDisappear { MotionManager.shared.stopUpdates() }
        }
      }
      .overlay {
        if interactive && !contents.posters.isEmpty && w > 0 && h > 0 {
          Color.clear.contentShape(Rectangle())
            .gesture(drag(size: proxy.size))
        }
      }
      .onChange(of: dragging) { if !dragging { contents.simulation.release() } }
      .onChange(of: interactive) { if !interactive { contents.simulation.release() } }
      .onChange(of: moving) { contents.simulation.release() }
      .onChange(of: proxy.size) { contents.simulation.release() }
    }
    .accessibilityHidden(true)
  }

  private func drag(size: CGSize) -> some Gesture {
    func point(_ location: CGPoint) -> CGPoint {
      CGPoint(x: location.x / size.width, y: location.y / size.height)
    }
    func velocity(_ value: DragGesture.Value) -> CGPoint {
      CGPoint(x: value.velocity.width / size.width, y: value.velocity.height / size.height)
    }
    return DragGesture(minimumDistance: 0)
      .updating($dragging) { value, state, _ in
        if !state { contents.simulation.grab(at: point(value.startLocation), size: size) }
        state = true
        contents.simulation.drag(to: point(value.location))
      }
      .onEnded { value in
        contents.simulation.release(velocity: moving ? velocity(value) : .zero)
      }
  }

  private func feedback(_ impact: Bool) {
    if impact && moving && UIDevice.current.userInterfaceIdiom == .phone {
      Haptic.play(with: .soft)
    }
  }
}

struct StickerSeal: View {
  let open: Bool
  let moving: Bool
  @State private var light = CGPoint.zero

  var body: some View {
    PouchLip(separation: open ? 1 : 0, front: true, light: moving ? light : .zero)
      .animation(moving ? .smooth(duration: 0.17) : nil, value: open)
      .overlay {
        if moving {
          PouchLight(light: $light)
            .onDisappear { light = .zero }
        }
      }
      .accessibilityHidden(true)
      .allowsHitTesting(false)
  }
}

struct StickerLight {
  private(set) var value: CGPoint?

  mutating func accept(_ next: CGPoint?) -> Bool {
    if let next, let value, hypot(next.x - value.x, next.y - value.y) <= 0.0001 { return false }
    guard next != value else { return false }
    value = next
    return true
  }
}

struct PouchLight: UIViewRepresentable {
  @Binding var light: CGPoint
  var onGravity: ((CGPoint) -> Void)?

  final class Sensor: UIView {
    private var samples: GravitySamples?
    var display: ((CGPoint) -> Void)?
    var onGravity: ((CGPoint) -> Void)?

    override func didMoveToWindow() {
      super.didMoveToWindow()
      samples = nil
      guard window != nil else { return }
      var light = StickerLight()
      let observer = GravitySamples { [weak self] gravity in
        guard let scene = self?.window?.windowScene else { return }
        let next = gravity.map {
          let tilt = StickerTilt(x: $0.x, y: $0.y, z: $0.z)
          let orientation = scene.effectiveGeometry.interfaceOrientation
          self?.onGravity?(tilt.gravity(in: orientation))
          return tilt.pouchLight(in: orientation)
        }
        if light.accept(next) { self?.display?(next ?? .zero) }
      }
      samples = observer
      MotionManager.shared.observeGravity(observer)
    }
  }

  func makeUIView(context: Context) -> Sensor { Sensor() }

  func updateUIView(_ view: Sensor, context: Context) {
    view.display = { light = $0 }
    view.onGravity = onGravity
  }

  static func dismantleUIView(_ view: Sensor, coordinator: ()) {
    view.display = nil
    view.onGravity = nil
  }
}

extension StickerTilt {
  func pouchLight(in orientation: UIInterfaceOrientation) -> CGPoint {
    let screen = gravity(in: orientation)
    return CGPoint(x: screen.x, y: z + 0.35 * (screen.y - 1))
  }
}

private struct PouchMotion: UIViewRepresentable {
  let update: (MotionManager, UIInterfaceOrientation) -> Void
  @ObservedObject private var motion = MotionManager.shared

  func makeUIView(context: Context) -> UIView { UIView() }

  func updateUIView(_ view: UIView, context: Context) {
    DispatchQueue.main.async { [weak view] in
      guard let scene = view?.window?.windowScene else { return }
      update(motion, scene.effectiveGeometry.interfaceOrientation)
    }
  }
}
