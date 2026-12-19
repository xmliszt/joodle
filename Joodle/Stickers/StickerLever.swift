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

@Observable
final class StickerLamp {
  var tilt = CGPoint.zero
  private(set) var power: CGFloat = 0
  private(set) var phase: CGFloat = 0

  var lighting: Shader.Argument { .float2(power, phase) }

  @MainActor
  func illuminate(powered: Bool, reduceMotion: Bool) async {
    phase = 0
    guard powered, !reduceMotion else {
      power = powered ? 1 : 0
      return
    }
    for level in [0.58, 0.82, 0.68, 0.94] {
      guard !Task.isCancelled else { return }
      power = level
      try? await Task.sleep(for: .milliseconds(58))
    }
    guard !Task.isCancelled else { return }
    power = 1
    let start = CACurrentMediaTime()
    while !Task.isCancelled {
      phase = (CACurrentMediaTime() - start).truncatingRemainder(dividingBy: 8) * .pi / 4
      try? await Task.sleep(for: .milliseconds(42))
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
