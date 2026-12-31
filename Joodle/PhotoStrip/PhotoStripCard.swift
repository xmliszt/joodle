import SwiftUI

struct PhotoStripCard: View {
  let strip: PhotoStrip
  let photo: UIImage?
  let placement: BackdropPlacement
  @GestureState private var touching = false

  var body: some View {
    let height = strip.exposed
    let hitHeight = max(44, height)
    ZStack(alignment: .top) {
      Color.clear
        .frame(width: 216, height: 290)
        .overlay(alignment: .top) {
          StripFace(strip: strip, photo: photo, placement: placement).offset(y: height - 224)
        }
        .overlay(alignment: .top) {
          PhotoHintView(strip: strip).offset(x: 9, y: height - 224)
        }
        .overlay(alignment: .top) {
          LinearGradient(
            stops: [
              .init(color: .black.opacity(0.46), location: 0),
              .init(color: .black.opacity(0.26), location: 0.12),
              .init(color: .black.opacity(0.125), location: 0.34),
              .init(color: .black.opacity(0.04), location: 0.66),
              .init(color: .clear, location: 1),
            ], startPoint: .top, endPoint: .bottom)
            .frame(width: 108, height: min(25, height * 0.46))
        }
        .clipped()
        .allowsHitTesting(false)
      Color.clear
        .frame(width: 108, height: hitHeight)
        .anchorPreference(key: FeatureTipReservedArea.self, value: .bounds) { $0 }
        .contentShape(StripTouch(exposed: height, cut: strip.layout.size.cut))
        .gesture(drag)
        .onChange(of: touching) { _, held in
          if !held { strip.cancel() }
        }
        .accessibilityElement()
        .accessibilityLabel("Photo strip")
        .accessibilityValue(strip.selected.name)
        .accessibilityHint(strip.saveHint)
        .accessibilityAdjustableAction { direction in
          strip.adjust(by: direction == .increment ? 1 : -1)
        }
        .allowsHitTesting(strip.feed == 1 && strip.slip == 0 && !strip.saving)
    }
    .frame(width: 216, height: 290)
    .opacity(strip.slip == 1 ? 0 : 1)
    .hidesFeatureTips(while: strip.holdsFeatureTips)
  }

  private var drag: some Gesture {
    DragGesture(minimumDistance: 0, coordinateSpace: .global)
      .updating($touching) { _, state, _ in state = true }
      .onChanged { strip.drag(strip.layout.coordinate($0.location)) }
      .onEnded { strip.release(strip.layout.coordinate($0.location)) }
  }
}

/// Does not read the strip's travel, so a pull moves the card without drawing its gradients again.
private struct StripFace: View {
  let strip: PhotoStrip
  let photo: UIImage?
  let placement: BackdropPlacement
  @Environment(\.colorScheme) private var scheme
  private var dark: Bool { scheme == .dark }
  private var size: PhotoStripSize { strip.layout.size }

  var body: some View {
    ZStack(alignment: .bottom) {
      StripStock(cut: size.cut).fill(RainbowPalette.dynamicColor(light: 0xA4A29D, dark: 0x88898C))
      StripStock(cut: size.cut).fill(StripPaper.gradient(dark: dark)).padding(.horizontal, 0.5).padding(.bottom, 1)
      PhotoPrint(strip: strip, photo: photo, placement: placement)
      PaperGrain()
        .clipShape(StripStock(cut: size.cut))
        .padding(.horizontal, 0.5)
        .padding(.bottom, 1)
      ForEach(PhotoStop.allCases, id: \.rawValue) { stop in
        Capsule()
          .fill(ridge(stop))
          .frame(width: size.tight ? 30 : 38, height: 2.65)
          .shadow(color: .white.opacity(dark ? 0.3 : 0.85), radius: 0.35, y: 0.8)
          .shadow(color: .black.opacity(0.18), radius: 0.5, y: -0.35)
          .offset(x: size.tight ? 21 : 0)
          .padding(.bottom, 17.3 - CGFloat(stop.rawValue) * 5.95)
      }
    }
    .frame(width: 108, height: 224)
    .clipShape(StripStock(cut: size.cut))
    .shadow(color: .black.opacity(dark ? 1 : 0.28), radius: 0.7, x: near.width, y: near.height)
    .shadow(color: .black.opacity(dark ? 0.66 : 0.25), radius: dark ? 5 : 4, x: middle.width, y: middle.height)
    .shadow(color: .black.opacity(dark ? 0.53 : 0.25), radius: 13, x: far.width, y: far.height)
  }

  private var near: CGSize { strip.layout.onCard(x: 0, y: 1) }
  private var middle: CGSize { strip.layout.onCard(x: 1, y: dark ? 6 : 4) }
  private var far: CGSize { strip.layout.onCard(x: 3, y: dark ? 18 : 14) }

  private func ridge(_ stop: PhotoStop) -> LinearGradient {
    let colors = [
      RainbowPalette.dynamicColor(light: 0x938F86, dark: 0x17171A),
      RainbowPalette.dynamicColor(light: 0xC2BEB5, dark: 0x252529),
    ]
    return LinearGradient(colors: strip.selected == stop ? [.appAccent, .appAccent] : colors,
                          startPoint: .top, endPoint: .bottom)
  }
}

struct StripPaper: View {
  @Environment(\.colorScheme) private var scheme

  var body: some View { Self.gradient(dark: scheme == .dark) }

  static func gradient(dark: Bool) -> LinearGradient {
    LinearGradient(
      stops: [
        .init(color: RainbowPalette.dynamicColor(light: 0xECEBE6, dark: 0x363639), location: 0),
        .init(color: RainbowPalette.dynamicColor(light: 0xFCFBF6, dark: 0x4B4B50), location: dark ? 0.62 : 0.65),
        .init(color: RainbowPalette.dynamicColor(light: 0xE5E4DE, dark: 0x39393C), location: 1),
      ],
      startPoint: .init(x: dark ? -0.308 : -0.275, y: dark ? 0.319 : 0.364),
      endPoint: .init(x: dark ? 1.308 : 1.275, y: dark ? 0.681 : 0.636))
  }
}

private struct PaperGrain: View {
  private static let tile: CGImage? = {
    let side = 192
    var pixels = [UInt8](repeating: 0, count: side * side * 4)
    var seed = 74_257
    for i in stride(from: 0, to: pixels.count, by: 4) {
      seed = seed * 16_807 % 2_147_483_647
      let value = Double(seed) / 2_147_483_647
      let alpha = UInt8((abs(value - 0.5) * 22).rounded())
      let intensity = value > 0.5 ? alpha : 0
      pixels[i] = intensity
      pixels[i + 1] = intensity
      pixels[i + 2] = intensity
      pixels[i + 3] = alpha
    }
    guard let data = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
    return CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32,
                   bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                   bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                   provider: data, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
  }()

  var body: some View {
    ZStack {
      if let tile = Self.tile {
        Image(decorative: tile, scale: 4).resizable(resizingMode: .tile)
      }
      LinearGradient(stops: [
        .init(color: .white.opacity(0.07), location: 0),
        .init(color: .clear, location: 0.67),
        .init(color: .white.opacity(0.067), location: 0.81),
        .init(color: .clear, location: 1),
      ], startPoint: .init(x: -0.325, y: 0.25), endPoint: .init(x: 1.325, y: 0.75))
      LinearGradient(stops: [
        .init(color: .black.opacity(0.035), location: 0),
        .init(color: .clear, location: 0.1),
        .init(color: .clear, location: 0.88),
        .init(color: .black.opacity(0.07), location: 1),
      ], startPoint: .leading, endPoint: .trailing)
    }
  }
}

private struct StripStock: Shape {
  let cut: CGFloat

  func path(in rect: CGRect) -> Path {
    var path = Path()
    path.move(to: .zero)
    path.addLine(to: CGPoint(x: rect.width, y: 0))
    path.addLine(to: CGPoint(x: rect.width, y: rect.height - cut))
    path.addLine(to: CGPoint(x: rect.width - cut, y: rect.height))
    path.addLine(to: CGPoint(x: cut, y: rect.height))
    path.addLine(to: CGPoint(x: 0, y: rect.height - cut))
    path.closeSubpath()
    return path
  }
}

private struct StripTouch: Shape {
  let exposed: CGFloat
  let cut: CGFloat

  func path(in rect: CGRect) -> Path {
    var path = StripStock(cut: cut).path(in: CGRect(x: 0, y: 0, width: rect.width, height: max(cut, exposed)))
    if rect.height > exposed {
      path.addRect(CGRect(x: cut, y: exposed, width: rect.width - 2 * cut, height: rect.height - exposed))
    }
    return path
  }
}

extension PhotoStop {
  var name: Text {
    switch self {
    case .paper: Text("Only lines")
    case .tracing: Text("Tracing photo")
    case .kept: Text("Keep the photo")
    }
  }
}

extension PhotoStrip {
  /// The label of the checkmark.
  var saveLabel: Text { editsDoodle && !hasLines ? Text("Delete Doodle") : saveHint }

  /// What the strip keeps of the photo and the lines.
  var saveHint: Text {
    guard hasLines else { return Text("Nothing to save") }
    return saveStop == .kept ? Text("Save photo and lines") : Text("Save lines only")
  }
}
