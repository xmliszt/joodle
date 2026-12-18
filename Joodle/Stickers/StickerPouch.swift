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

struct StickerPouch: View {
  let open: Bool
  let settled: Bool
  let moving: Bool
  let posters: [StickerPoster]
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var gravity = CGPoint(x: 0, y: 1)

  var body: some View {
    GeometryReader { proxy in
      let w = proxy.size.width
      let h = proxy.size.height
      let pile = StickerPile(gravity: moving ? gravity : CGPoint(x: 0, y: 1))
      ZStack {
        RoundedRectangle(cornerRadius: 5)
          .fill(.white.opacity(0.22))
          .shadow(color: .black.opacity(0.35), radius: 12, y: 9)
        ForEach(posters.indices.reversed(), id: \.self) { index in
          let center = pile.center(index: index, count: posters.count)
          let angle = index.isMultiple(of: 2) ? -11.0 : 9.0
          let shift = settled ? (index.isMultiple(of: 2) ? -0.04 : 0.04) : 0
          Image(uiImage: posters[index].image)
            .resizable().scaledToFit()
            .frame(width: w * 0.48, height: w * 0.48)
            .shadow(color: posters[index].backing ?? .black.opacity(0.3), radius: 3, y: 3)
            .rotationEffect(.degrees(angle + Double(index) + pile.gravity.x * 12 + shift * 120))
            .position(x: w * (center.x + shift), y: h * center.y)
        }
      }
      .clipped()
      .shadow(color: .black.opacity(0.13), radius: 7, y: 6)
      .animation(moving ? .spring(duration: 0.36, bounce: 0.21) : nil, value: gravity)
      .overlay(alignment: .top) {
        if open && !reduceMotion {
          Ellipse()
            .fill(LinearGradient(colors: [.gray, .black.opacity(0.76), .blue.opacity(0.25)], startPoint: .top, endPoint: .bottom))
            .stroke(.white.opacity(0.92), lineWidth: 2)
            .frame(height: h * 0.14)
            .offset(y: -h * 0.055)
            .transition(.scale(scale: 0.1, anchor: .center).combined(with: .opacity))
        }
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
      let top = open ? h * 0.075 : 0
      ZStack(alignment: .top) {
        Image(decorative: "StickerPlastic").resizable()
        RadialGradient(colors: [.white.opacity(0.29), .clear],
                       center: StickerPile(gravity: moving ? gravity : .zero).highlight,
                       startRadius: 0, endRadius: w * 0.45)
        HStack {
          Text(verbatim: "joodle").font(.system(size: w * 0.054, weight: .bold, design: .rounded)).accessibilityHidden(true)
          Spacer()
          HStack(spacing: 2) {
            ForEach(0..<3, id: \.self) { _ in
              Image(systemName: "chevron.up").font(.system(size: w * 0.03, weight: .bold)).accessibilityHidden(true)
            }
          }
        }
        .padding(.horizontal, w * 0.04)
        .frame(height: h * 0.102)
        .foregroundStyle(Color(red: 0.14, green: 0.35, blue: 0.52))
        .overlay(alignment: .bottom) {
          Rectangle().fill(.blue.opacity(0.6)).frame(height: 1.5).padding(.horizontal, 4)
        }
        if moving { PouchMotion(gravity: $gravity) }
      }
      .frame(width: w, height: h - top)
      .offset(y: top)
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
