import SwiftUI

struct StickerLever: View {
  @Binding var animated: Bool
  let image: UIImage
  let moving: Bool
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @GestureState(resetTransaction: Transaction(animation: .smooth(duration: 0.2))) private var drag: CGFloat?
  @State private var light = CGPoint.zero

  private var active: Bool { moving && !reduceMotion }
  private var progress: CGFloat { drag ?? (animated ? 1 : 0) }

  var body: some View {
    GeometryReader { proxy in
      let width = min(180, proxy.size.width * 0.43)
      HStack(spacing: 4) {
        endpoint(false)
        StickerLatch(width: width, image: image, progress: progress, light: active ? light : .zero, moving: active)
          .background {
            if active {
              LeverLight(light: $light)
                .allowsHitTesting(false)
                .onDisappear { light = .zero }
            }
          }
          .frame(minHeight: 44)
          .contentShape(Rectangle())
          .gesture(DragGesture(minimumDistance: 4)
            .updating($drag) { value, state, _ in
              guard !reduceMotion else { return }
              state = min(1, max(0, (value.location.x / width - 0.14) / 0.72))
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
  }

  private func select(_ value: Bool) {
    guard value != animated else { return }
    withAnimation(reduceMotion ? nil : .smooth(duration: 0.2)) { animated = value }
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
  let light: CGPoint
  let moving: Bool

  var body: some View {
    ZStack {
      Rectangle()
        .fill(ShaderLibrary.stickerPlate(.float(width), .float2(light), .float(progress)))
        .shadow(color: .black.opacity(0.38), radius: 1.5, y: 2)
      StickerFilm(image: image, progress: progress, moving: moving)
        .padding(.horizontal, width * 0.113)
        .padding(.vertical, width * 0.039)
      StickerHandle(progress: progress, width: width, light: light)
    }
    .frame(width: width, height: width * 0.32)
  }
}

private struct StickerFilm: View {
  let image: UIImage
  let progress: CGFloat
  let moving: Bool
  @State private var filmstrip = StickerFilmstrip()
  @State private var speed: CGFloat = 0

  var body: some View {
    ZStack {
      Color(white: 0.12)
      Color.brown.opacity(progress)
      GeometryReader { proxy in
        let side = proxy.size.width / 4
        let offset = moving && progress > 0 ? filmstrip.offset : 0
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
                    .opacity(progress)
                }
                .clipShape(.rect(cornerRadius: 2))
                .padding(.horizontal, 1)
              perforations
            }
            .frame(width: side)
          }
        }
        .offset(x: side * (offset - 1))
      }
      .padding(.vertical, 2)
      LinearGradient(colors: [.black.opacity(0.68), .clear, .clear, .black.opacity(0.62)],
                     startPoint: .top, endPoint: .bottom)
    }
    .clipShape(.rect(cornerRadius: 5))
    .onChange(of: progress, initial: true) { speed = progress }
    .task(id: moving && progress > 0) {
      guard moving && progress > 0 else {
        filmstrip = StickerFilmstrip()
        return
      }
      var last = CACurrentMediaTime()
      while !Task.isCancelled {
        try? await Task.sleep(for: .milliseconds(33))
        guard !Task.isCancelled else { return }
        let now = CACurrentMediaTime()
        filmstrip.advance(elapsed: now - last, progress: speed)
        last = now
      }
    }
  }

  private var perforations: some View {
    HStack(spacing: 3) {
      ForEach(0..<3, id: \.self) { _ in
        RoundedRectangle(cornerRadius: 1).fill(.white.opacity(0.6 + 0.4 * progress))
      }
    }
    .frame(height: 4)
    .padding(.horizontal, 2)
  }
}

struct StickerFilmstrip {
  private(set) var offset: CGFloat = 0

  mutating func advance(elapsed: TimeInterval, progress: CGFloat) {
    let framesPerSecond = 3.5 * 0.048 / 0.033
    offset = progress > 0 ? (offset + elapsed * framesPerSecond * progress).truncatingRemainder(dividingBy: 1) : 0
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
  private var pivotY: CGFloat { 0.06 * sqrt(1 - stop * stop) }
  private var grip: CGPoint { CGPoint(x: 0.355 * reach, y: -0.06 * depth) }
  private var height: CGFloat { 0.35 * depth }
  private var scale: CGFloat { 1 / (1 - height / 1.35) }
  var tip: CGPoint {
    CGPoint(x: width * grip.x * scale, y: width * (pivotY + grip.y) * scale)
  }
  var diameter: CGFloat { width * 0.122 * scale }

  var body: some View {
    Rectangle()
      .fill(ShaderLibrary.stickerHandle(
        .float(width), .float4(grip.x, grip.y, height, pivotY), .float2(light)))
      .shadow(color: .black.opacity(0.76), radius: width * 0.019 * depth,
              x: width * 0.012 * depth, y: width * 0.048 * depth)
  }
}

private struct LeverLight: UIViewRepresentable {
  @Binding var light: CGPoint

  final class Sensor: UIView {
    var display: ((CGPoint) -> Void)?
    private var samples: GravitySamples?

    override func didMoveToWindow() {
      super.didMoveToWindow()
      samples = nil
      guard window != nil else { return }
      var light = StickerLight()
      let observer = GravitySamples { [weak self] gravity in
        guard let scene = self?.window?.windowScene else { return }
        let next = gravity.map {
          StickerTilt(x: $0.x, y: $0.y, z: $0.z).pouchLight(in: scene.effectiveGeometry.interfaceOrientation)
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
  }

  static func dismantleUIView(_ view: Sensor, coordinator: ()) {
    view.display = nil
  }
}
