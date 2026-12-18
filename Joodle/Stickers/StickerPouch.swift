import SwiftUI

struct StickerPile {
  let gravity: CGPoint

  var highlight: UnitPoint {
    UnitPoint(x: 0.5 + 0.38 * gravity.x, y: 0.5 + 0.36 * gravity.y)
  }

  func center(index: Int, count: Int) -> UnitPoint {
    let row = index / 2
    let single = index == count - 1 && count % 2 == 1
    let x = single ? 0.5 : (index.isMultiple(of: 2) ? 0.28 : 0.72)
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

private struct PouchLip: View, Animatable {
  var separation: CGFloat
  let front: Bool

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
      context.translateBy(x: 0, y: padding)
      let w = size.width
      let h = size.height
      let rise = separation * StickerMouth.rise(height: h, front: front)
      func edge(_ y: CGFloat) -> Path {
        Path { path in
          path.move(to: CGPoint(x: 0, y: y))
          path.addQuadCurve(to: CGPoint(x: w, y: y), control: CGPoint(x: w / 2, y: y + 2 * rise * (1 - y / h)))
        }
      }
      let image = context.resolve(Image(decorative: "StickerPlastic"))
      let strips = separation == 0 ? 1 : 128
      for i in 0..<strips {
        let x = CGFloat(i) / CGFloat(strips)
        let top = rise * StickerMouth.bow(x + 0.5 / CGFloat(strips))
        var slice = context
        slice.clip(to: Path(CGRect(x: x * w, y: -h * 0.05, width: w / CGFloat(strips), height: h * 1.05)),
                   style: FillStyle(antialiased: false))
        slice.draw(image, in: CGRect(x: 0, y: top, width: w, height: h - top))
      }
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
        for (x, label) in [(0.106, "joodle"), (0.91, "⌃⌃⌃")] {
          var stamp = context
          stamp.translateBy(x: x * w, y: h * 0.055 + rise * StickerMouth.bow(x) * 0.945)
          stamp.rotate(by: .radians(atan(4 * rise * (1 - 2 * x) / w)))
          let text = Text(verbatim: label).font(.system(size: w * 0.05, weight: .bold, design: .rounded))
            .foregroundColor(Color(red: 0.14, green: 0.35, blue: 0.52))
          stamp.draw(text, at: .zero)
        }
      }
    }
  }
}

struct StickerPiece {
  let poster: StickerPoster
  let footprint: StickerFootprint
}

struct StickerPouch: View {
  let open: Bool
  let moving: Bool
  let posters: [StickerPiece]
  @State private var gravity = CGPoint(x: 0, y: 1)
  @State private var simulation = StickerSimulation()

  private var simulating: Bool {
    moving && !posters.isEmpty && !simulation.isResting(gravity: gravity)
  }

  var body: some View {
    GeometryReader { proxy in
      let w = proxy.size.width
      let h = proxy.size.height
      ZStack {
        RoundedRectangle(cornerRadius: 5)
          .fill(.white.opacity(0.22))
          .shadow(color: .black.opacity(0.35), radius: 12, y: 9)
        ForEach(simulation.bodies.indices.prefix(posters.count).reversed(), id: \.self) { index in
          let body = simulation.bodies[index]
          Image(uiImage: posters[index].poster.image)
            .resizable().scaledToFit()
            .frame(width: w * StickerFootprint.width, height: w * StickerFootprint.width)
            .shadow(color: posters[index].poster.backing ?? .black.opacity(0.3), radius: 3, y: 3)
            .rotationEffect(.degrees(body.angle))
            .position(x: w * body.center.x, y: h * body.center.y)
        }
      }
      .clipped()
      .shadow(color: .black.opacity(0.13), radius: 7, y: 6)
      .onChange(of: posters.map(\.footprint), initial: true) { _, footprints in simulation.resize(footprints) }
      .task(id: simulating) {
        guard simulating else { return }
        var last = CACurrentMediaTime()
        while !Task.isCancelled {
          try? await Task.sleep(for: .milliseconds(16))
          guard !Task.isCancelled else { return }
          let now = CACurrentMediaTime()
          if simulation.advance(gravity: gravity, elapsed: now - last),
             UIDevice.current.userInterfaceIdiom == .phone {
            Haptic.play(with: .soft)
          }
          last = now
        }
      }
      .overlay {
        PouchLip(separation: open ? 1 : 0, front: false)
          .opacity(open ? 0.95 : 0)
      }
      .overlay {
        if moving {
          PouchMotion(gravity: $gravity)
            .onAppear { MotionManager.shared.startUpdates() }
            .onDisappear { MotionManager.shared.stopUpdates() }
        }
      }
    }
    .accessibilityHidden(true)
  }
}

struct StickerSeal: View {
  let open: Bool
  let moving: Bool
  @State private var gravity = CGPoint.zero

  var body: some View {
    GeometryReader { proxy in
      let w = proxy.size.width
      let h = proxy.size.height
      ZStack {
        PouchLip(separation: open ? 1 : 0, front: true)
        RadialGradient(colors: [.white.opacity(0.29), .clear],
                       center: StickerPile(gravity: moving ? gravity : .zero).highlight,
                       startRadius: 0, endRadius: w * 0.45)
        if moving { PouchMotion(gravity: $gravity) }
      }
      .frame(width: w, height: h)
    }
    .accessibilityElement(children: .ignore)
    .accessibilityHidden(true)
    .allowsHitTesting(false)
  }
}

private struct PouchMotion: UIViewRepresentable {
  @Binding var gravity: CGPoint
  @ObservedObject private var motion = MotionManager.shared

  func makeUIView(context: Context) -> UIView { UIView() }

  func updateUIView(_ view: UIView, context: Context) {
    guard motion.isActive, let scene = view.window?.windowScene else { return }
    let sample = StickerTilt(x: motion.gravityX, y: motion.gravityY, z: motion.gravityZ)
    let value = sample.gravity(in: scene.effectiveGeometry.interfaceOrientation)
    if value != gravity { DispatchQueue.main.async { gravity = value } }
  }
}
