import SwiftUI

struct PhotoCanvasControls: View {
  @ObservedObject var camera: CameraReferenceContext
  let radius: CGFloat

  var body: some View {
    let strip = camera.strip
    let band = strip.active ? strip.band : PhotoRotationDial.defaultBandWidth
    GeometryReader { geometry in
      if strip.active, strip.visible {
        let frame = geometry.frame(in: .global)
        let center = CGPoint(x: geometry.size.width / 2, y: geometry.size.height / 2)
        let normal = CGVector(dx: -sin(strip.layout.angle.radians), dy: cos(strip.layout.angle.radians))
        let radius = abs(normal.dy) < 0.5 ? center.x : center.y
        let across = strip.layout.centerY.map { CGPoint(x: center.x, y: $0 - frame.minY) } ?? center
        let axis = strip.layout.coordinate(CGPoint(x: frame.midX, y: frame.midY)) + radius
        PhotoStripCard(strip: strip, photo: camera.backdropImage, placement: camera.placement)
          .rotationEffect(strip.layout.angle)
          .position(x: across.x + (radius + band + 145) * normal.dx,
                    y: across.y + (radius + band + 145) * normal.dy)
          .onChange(of: axis, initial: true) { _, rim in strip.setRim(rim) }
      }
      if band > 0 {
        PhotoRotationDial(
          rotation: camera.backdropRotation,
          onRotationChange: { camera.setBackdropRotation($0) },
          onReset: { camera.levelAndRecenterBackdrop() },
          innerSize: geometry.size,
          innerCornerRadius: radius, bandWidth: band,
          photoStrip: strip
        )
        .featureTip(FeatureTipDefinitions.AnchorID.photoRotationBelt, resolution: .touch)
        .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
        .allowsHitTesting(!strip.saving)
      }
    }
    .background {
      if strip.active, band > 0 {
        let shape = RotationBand(bandWidth: band, innerCornerRadius: radius)
        Canvas { context, size in
          let frame = CGRect(origin: .zero, size: size).insetBy(dx: 1, dy: 1)
          let paths = shape.paths(in: frame)
          context.fill(paths.band, with: .color(.black), style: FillStyle(eoFill: true))
          context.stroke(paths.outline, with: .color(.white.opacity(0.2)), lineWidth: 1)
        }
        .padding(-PhotoRotationDial.defaultBandWidth - 1)
        .allowsHitTesting(false)
      }
    }
  }
}

struct CanvasPromptSpace: View {
  let prompt: String?
  let id: UUID
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var height: CGFloat = 0

  var body: some View {
    VStack(spacing: 0) {
      if let prompt {
        InspirationPromptView(prompt: prompt)
          .id(id)
          .padding(.horizontal, 20)
          .padding(.top, 12)
          .padding(.bottom, 4)
          .transition(.opacity)
      }
    }
    .fixedSize(horizontal: false, vertical: true)
    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { measured in
      withAnimation(reduceMotion ? nil : .springFkingSatifying) { height = measured }
    }
    .modifier(PromptHeight(height: height))
    .clipped()
  }
}

// Lay out the glass at each height so the dial, its gesture and the strip all see the same edge.
private struct PromptHeight: ViewModifier, Animatable {
  var height: CGFloat
  var animatableData: CGFloat {
    get { height }
    set { height = newValue }
  }

  func body(content: Content) -> some View {
    content.frame(height: max(0, height), alignment: .top)
  }
}
