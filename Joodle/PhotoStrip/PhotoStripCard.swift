import SwiftUI

struct PhotoStripCard: View {
  let strip: PhotoStrip
  @Environment(\.colorScheme) private var scheme
  @GestureState private var touching = false

  private var dark: Bool { scheme == .dark }

  private var stock: LinearGradient {
    LinearGradient(
      colors: [
        RainbowPalette.dynamicColor(light: 0xECEBE6, dark: 0x363639),
        RainbowPalette.dynamicColor(light: 0xFCFBF6, dark: 0x4B4B50),
        RainbowPalette.dynamicColor(light: 0xE5E4DE, dark: 0x39393C),
      ],
      startPoint: .init(x: 0, y: 0.38), endPoint: .init(x: 1, y: 0.62))
  }

  var body: some View {
    let height = strip.exposed
    let hitHeight = max(44, height)
    ZStack(alignment: .top) {
      Color.clear
        .frame(width: 216, height: 290)
        .overlay(alignment: .top) {
          card.offset(y: height - 224)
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
        .contentShape(StripTouch(exposed: height))
        .gesture(drag)
        .onChange(of: touching) { _, held in
          if !held { strip.cancel() }
        }
        .accessibilityElement()
        .accessibilityLabel("Photo strip")
        .accessibilityValue(strip.selected.name)
        .accessibilityHint(strip.saveLabel)
        .accessibilityAdjustableAction { direction in
          strip.adjust(by: direction == .increment ? 1 : -1)
        }
        .allowsHitTesting(strip.feed == 1 && !strip.saving)
    }
    .frame(width: 216, height: 290)
  }

  private var drag: some Gesture {
    DragGesture(minimumDistance: 0, coordinateSpace: .global)
      .updating($touching) { _, state, _ in state = true }
      .onChanged { strip.drag(strip.layout.coordinate($0.location)) }
      .onEnded { strip.release(strip.layout.coordinate($0.location)) }
  }

  private var card: some View {
    ZStack(alignment: .bottom) {
      StripStock().fill(RainbowPalette.dynamicColor(light: 0xA4A29D, dark: 0x88898C))
      StripStock().fill(stock).padding(.horizontal, 0.5).padding(.bottom, 1)
      PhotoPrint(strip: strip, stock: stock)
      ForEach(PhotoStop.allCases, id: \.rawValue) { stop in
        Capsule()
          .fill(ridge(stop))
          .frame(width: 38, height: 2.65)
          .shadow(color: .white.opacity(dark ? 0.3 : 0.85), radius: 0.35, y: 0.8)
          .shadow(color: .black.opacity(0.18), radius: 0.5, y: -0.35)
          .padding(.bottom, 17.3 - CGFloat(stop.rawValue) * 5.95)
      }
    }
    .frame(width: 108, height: 224)
    .clipShape(StripStock())
    .shadow(color: .black.opacity(dark ? 1 : 0.28), radius: 0.7, y: 1)
    .shadow(color: .black.opacity(dark ? 0.66 : 0.25), radius: dark ? 5 : 4, x: 1, y: dark ? 6 : 4)
    .shadow(color: .black.opacity(dark ? 0.53 : 0.25), radius: 13, x: 3, y: dark ? 18 : 14)
  }

  private func ridge(_ stop: PhotoStop) -> LinearGradient {
    let colors = [
      RainbowPalette.dynamicColor(light: 0x938F86, dark: 0x17171A),
      RainbowPalette.dynamicColor(light: 0xC2BEB5, dark: 0x252529),
    ]
    return LinearGradient(colors: strip.selected == stop ? [.appAccent, .appAccent] : colors,
                          startPoint: .top, endPoint: .bottom)
  }
}

private struct StripStock: Shape {
  func path(in rect: CGRect) -> Path {
    var path = Path()
    path.move(to: .zero)
    path.addLine(to: CGPoint(x: rect.width, y: 0))
    path.addLine(to: CGPoint(x: rect.width, y: rect.height - 22))
    path.addLine(to: CGPoint(x: rect.width - 22, y: rect.height))
    path.addLine(to: CGPoint(x: 22, y: rect.height))
    path.addLine(to: CGPoint(x: 0, y: rect.height - 22))
    path.closeSubpath()
    return path
  }
}

private struct StripTouch: Shape {
  let exposed: CGFloat

  func path(in rect: CGRect) -> Path {
    var path = StripStock().path(in: CGRect(x: 0, y: 0, width: rect.width, height: max(22, exposed)))
    if rect.height > exposed {
      path.addRect(CGRect(x: 22, y: exposed, width: rect.width - 44, height: rect.height - exposed))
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
  var saveLabel: Text {
    guard hasLines else { return Text("Nothing to save") }
    return saveStop == .kept ? Text("Save photo and lines") : Text("Save lines only")
  }
}
