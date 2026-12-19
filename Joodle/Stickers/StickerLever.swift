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

struct StickerMarquee {
  static let ignition: TimeInterval = 0.5
  static let lap: TimeInterval = 3
  private static let levels = [(0.0, 0.0), (0.07, 0.82), (0.15, 0.58), (0.26, 0.93), (0.37, 0.73), (ignition, 1.0)]

  private(set) var elapsed: TimeInterval = 0

  var phase: CGFloat {
    max(0, elapsed - Self.ignition).truncatingRemainder(dividingBy: Self.lap) / Self.lap
  }

  var power: CGFloat {
    guard elapsed < Self.ignition else { return 1 }
    for (start, end) in zip(Self.levels, Self.levels.dropFirst()) where elapsed < end.0 {
      let t = (elapsed - start.0) / (end.0 - start.0)
      return start.1 + (end.1 - start.1) * t * t * (3 - 2 * t)
    }
    return 1
  }

  mutating func advance(by interval: TimeInterval) {
    elapsed += max(0, interval)
  }

  mutating func pause(powered: Bool) {
    elapsed = powered ? max(elapsed, Self.ignition) : 0
  }
}

@Observable
final class StickerLamp {
  var tilt = CGPoint.zero
  private(set) var power: CGFloat = 0
  private(set) var phase: CGFloat = 0
  @ObservationIgnored private var marquee = StickerMarquee()

  var lighting: Shader.Argument { .float2(power, phase) }

  @MainActor
  func illuminate(powered: Bool, visible: Bool = true, reduceMotion: Bool) async {
    guard powered, visible, !reduceMotion else {
      marquee.pause(powered: powered)
      power = powered && visible ? 0.6 : 0
      phase = 0
      return
    }
    var previous = CACurrentMediaTime()
    while !Task.isCancelled {
      let now = CACurrentMediaTime()
      marquee.advance(by: now - previous)
      previous = now
      power = marquee.power
      phase = marquee.phase
      try? await Task.sleep(for: .milliseconds(33))
    }
  }
}

struct StickerLever: View {
  @Binding var animated: Bool
  let lamp: StickerLamp
  let moving: Bool
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @GestureState private var dragging = false
  @State private var travel = StickerLeverTravel()

  private var progress: CGFloat { travel.position ?? (animated ? 1 : 0) }

  var body: some View {
    GeometryReader { proxy in
      let size = proxy.size
      let inset = min(size.width * 0.48, size.height * 0.21)
      let range = max(1, size.height - 2 * inset)
      StickerArm(size: size, progress: progress, range: range, lamp: lamp)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 4)
          .updating($dragging) { _, state, _ in state = true }
          .onChanged { value in
            guard moving else { return }
            commit(travel.track((value.location.y - inset) / range))
          }
          .onEnded { value in select(value.location.y >= size.height / 2) })
        .onTapGesture { point in select(point.y >= size.height / 2) }
        .accessibilityRepresentation {
          Toggle("Animated", isOn: Binding(get: { animated }, set: select))
        }
        .onChange(of: size) { travel = StickerLeverTravel() }
    }
    .allowsHitTesting(moving)
    .disabled(!moving)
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
}

struct StickerArm: View {
  let size: CGSize
  let progress: CGFloat
  let range: CGFloat
  let lamp: StickerLamp

  var body: some View {
    let depth = 4 * progress * (1 - progress)
    let shadow = Color.black.opacity(0.32)
    ZStack {
      Rectangle()
        .fill(ShaderLibrary.stickerPlate(.float2(size), .float2(lamp.tilt), lamp.lighting))
        .shadow(color: shadow, radius: 2, y: 2)
      Rectangle()
        .fill(ShaderLibrary.stickerHandle(.float2(size), .float((progress - 0.5) * range),
                                          .float(depth), .float2(lamp.tilt), lamp.lighting))
        .shadow(color: shadow, radius: 2 + depth * 4, x: 2 + depth * 2, y: 4 + depth * 6)
    }
    .frame(width: size.width, height: size.height)
  }
}

struct StickerSpill: View {
  let lamp: StickerLamp

  var body: some View {
    if lamp.power > 0 {
      GeometryReader { proxy in
        Rectangle().fill(ShaderLibrary.stickerSpill(.float2(proxy.size), lamp.lighting))
      }
      .ignoresSafeArea()
      .allowsHitTesting(false)
      .accessibilityHidden(true)
    }
  }
}
