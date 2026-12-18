import SwiftUI

struct StickerLeverTravel {
  struct Snap: Equatable {
    let id = UUID()
    let start: CGFloat
    let end: CGFloat
  }

  private(set) var position: CGFloat?
  private(set) var snap: Snap?

  mutating func track(_ fraction: CGFloat) -> Bool? {
    snap = nil
    position = min(1, max(0, fraction))
    return seat()
  }

  mutating func select(_ value: Bool, powered: Bool, reduceMotion: Bool) -> Bool? {
    let start = position ?? (powered ? 1 : 0)
    let end: CGFloat = value ? 1 : 0
    if reduceMotion || start == end { return track(end) }
    snap = Snap(start: start, end: end)
    return nil
  }

  mutating func advance(_ transition: Snap, fraction: CGFloat) -> Bool? {
    guard transition == snap else { return nil }
    if fraction >= 1 { return track(transition.end) }
    let t = fraction * fraction * (3 - 2 * fraction)
    position = transition.start + (transition.end - transition.start) * t
    return nil
  }

  private mutating func seat() -> Bool? {
    guard position == 0 || position == 1 else { return nil }
    let powered = position == 1
    position = nil
    return powered
  }
}

struct StickerLever: View {
  @Binding var animated: Bool
  let image: UIImage
  let moving: Bool
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @GestureState private var dragging = false
  @State private var travel = StickerLeverTravel()
  @State private var light = CGPoint.zero

  private var active: Bool { moving && !reduceMotion }
  private var progress: CGFloat { travel.position ?? (animated ? 1 : 0) }

  var body: some View {
    GeometryReader { proxy in
      let width = min(180, proxy.size.width * 0.43)
      HStack(spacing: 4) {
        endpoint(false)
        StickerLatch(width: width, image: image, progress: progress, powered: animated, light: active ? light : .zero, moving: active)
          .background {
            if active {
              PouchLight(light: $light)
                .allowsHitTesting(false)
                .onDisappear { light = .zero }
            }
          }
          .frame(minHeight: 44)
          .contentShape(Rectangle())
          .gesture(DragGesture(minimumDistance: 4)
            .updating($dragging) { _, state, _ in state = true }
            .onChanged { value in
              guard moving else { return }
              commit(travel.track((value.location.x / width - 0.14) / 0.72))
            }
            .onEnded { value in select(value.location.x >= width / 2) })
          .onTapGesture { point in select(point.x >= width / 2) }
          .accessibilityElement(children: .ignore)
          .accessibilityHidden(true)
        endpoint(true)
      }
      .frame(height: proxy.size.height)
    }
    .frame(height: 62)
    .transaction { $0.animation = nil }
    .onChange(of: dragging) {
      if !dragging, travel.snap == nil, travel.position != nil { select(animated) }
    }
    .onChange(of: moving) { travel = StickerLeverTravel() }
    .onChange(of: reduceMotion) { travel = StickerLeverTravel() }
    .onDisappear { travel = StickerLeverTravel() }
    .task(id: travel.snap) { [snap = travel.snap] in
      guard let snap else { return }
      let start = CACurrentMediaTime()
      while !Task.isCancelled && travel.snap == snap {
        commit(travel.advance(snap, fraction: (CACurrentMediaTime() - start) / 0.2))
        try? await Task.sleep(for: .milliseconds(16))
      }
    }
  }

  private func select(_ value: Bool) {
    guard moving else { return }
    commit(travel.select(value, powered: animated, reduceMotion: reduceMotion))
  }

  private func commit(_ value: Bool?) {
    guard moving, let value, value != animated else { return }
    animated = value
    Haptic.play()
  }

  private func endpoint(_ value: Bool) -> some View {
    Button { select(value) } label: {
      Text(value ? "Animated" : "Still")
        .font(.subheadline.weight(value == animated ? .bold : .medium))
        .lineLimit(1).minimumScaleFactor(0.55)
        .foregroundStyle(value == animated ? Color.primary : .secondary)
        .overlay(alignment: .bottom) {
          if value == animated {
            Capsule().fill(Color.appAccent).frame(width: 20, height: 3).offset(y: 7)
          }
        }
        .frame(maxWidth: .infinity, minHeight: 44)
        .contentShape(Rectangle())
    }
    .buttonStyle(.plain)
    .accessibilityAddTraits(value == animated ? .isSelected : [])
  }
}

struct StickerLatch: View {
  let width: CGFloat
  let image: UIImage
  let progress: CGFloat
  let powered: Bool
  let light: CGPoint
  let moving: Bool

  var body: some View {
    ZStack {
      Rectangle()
        .fill(ShaderLibrary.stickerPlate(.float(width), .float2(light), .float(powered ? 1 : 0)))
        .shadow(color: .black.opacity(0.38), radius: 1.5, y: 2)
      StickerFilm(image: image, powered: powered, moving: moving)
        .padding(.horizontal, width * 0.113)
        .padding(.vertical, width * 0.039)
      StickerHandle(progress: progress, width: width, light: light)
    }
    .frame(width: width, height: width * 0.32)
  }
}

private struct StickerFilm: View {
  let image: UIImage
  let powered: Bool
  let moving: Bool
  @State private var filmstrip = StickerFilmstrip()

  var body: some View {
    ZStack {
      Color(white: 0.12)
      Color.brown.opacity(powered ? 1 : 0)
      GeometryReader { proxy in
        let side = proxy.size.width / 4
        HStack(spacing: 0) {
          ForEach(0..<5, id: \.self) { _ in
            VStack(spacing: 2) {
              perforations
              Image(uiImage: image)
                .renderingMode(.template)
                .resizable().scaledToFit()
                .foregroundStyle(.black.opacity(0.64))
                .padding(2)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background {
                  Color(white: 0.51)
                  LinearGradient(colors: [.orange, Color(white: 1), .orange], startPoint: .top, endPoint: .bottom)
                    .opacity(powered ? 1 : 0)
                }
                .clipShape(.rect(cornerRadius: 2))
                .padding(.horizontal, 1)
              perforations
            }
            .frame(width: side)
          }
        }
        .offset(x: side * (filmstrip.offset - 1))
      }
      .padding(.vertical, 2)
      LinearGradient(colors: [.black.opacity(0.68), .clear, .clear, .black.opacity(0.62)],
                     startPoint: .top, endPoint: .bottom)
    }
    .clipShape(.rect(cornerRadius: 5))
    .task(id: moving && powered) {
      guard moving && powered else { return }
      var last = CACurrentMediaTime()
      while !Task.isCancelled {
        try? await Task.sleep(for: .milliseconds(33))
        guard !Task.isCancelled else { return }
        let now = CACurrentMediaTime()
        filmstrip.advance(elapsed: now - last)
        last = now
      }
    }
  }

  private var perforations: some View {
    HStack(spacing: 3) {
      ForEach(0..<3, id: \.self) { _ in
        RoundedRectangle(cornerRadius: 1).fill(.white.opacity(powered ? 1 : 0.6))
      }
    }
    .frame(height: 4)
    .padding(.horizontal, 2)
  }
}

struct StickerFilmstrip {
  private(set) var offset: CGFloat = 0

  mutating func advance(elapsed: TimeInterval) {
    let framesPerSecond = 3.5 * 0.048 / 0.033
    offset = (offset + elapsed * framesPerSecond).truncatingRemainder(dividingBy: 1)
  }
}

struct StickerHandle: View, Animatable {
  var progress: CGFloat
  let width: CGFloat
  var light = CGPoint.zero

  var animatableData: CGFloat {
    get { progress }
    set { progress = newValue }
  }

  private var stop: CGFloat { 0.9 }
  private var reach: CGFloat { (progress * 2 - 1) * stop }
  var depth: CGFloat { sqrt(max(0, 1 - reach * reach)) }
  private var grip: CGPoint { CGPoint(x: 0.355 * reach, y: -0.001 * (depth - sqrt(1 - stop * stop))) }
  private var height: CGFloat { 0.35 * depth }
  private var scale: CGFloat { 1 / (1 - height / 1.35) }
  var tip: CGPoint {
    CGPoint(x: width * grip.x * scale, y: width * grip.y * scale)
  }
  var diameter: CGFloat { width * 0.122 * scale }

  var body: some View {
    Rectangle()
      .fill(ShaderLibrary.stickerHandle(
        .float(width), .float3(grip.x, grip.y, height), .float2(light)))
      .shadow(color: .black.opacity(0.76), radius: width * 0.019 * depth,
              x: width * 0.012 * depth, y: width * 0.026 * depth)
  }
}
